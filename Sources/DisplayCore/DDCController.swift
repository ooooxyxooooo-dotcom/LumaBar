import CoreGraphics
import Foundation
import IOKit

/// Handles Apple Silicon `IOAVService` DDC/CI reads and writes on a dedicated serial queue.
public final class DDCController {
    private struct ServiceEntry {
        let service: CFTypeRef
        let edidIdentity: EDIDIdentity?
    }

    private struct VCPKey: Hashable {
        let displayID: CGDirectDisplayID
        let vcp: UInt8
    }

    private let queue = DispatchQueue(label: "com.lumabar.ddc", qos: .userInitiated)
    private var servicesByDisplay: [CGDirectDisplayID: CFTypeRef] = [:]
    private var maxValues: [VCPKey: UInt16] = [:]
    private var pendingWrites: [VCPKey: UInt16] = [:]
    private var scheduledFlush: [VCPKey: DispatchWorkItem] = [:]

    public init() {}

    /// Re-discovers external `DCPAVServiceProxy` services asynchronously so the main thread is never blocked.
    public func refreshServices(externalDisplayIDs: [CGDirectDisplayID], completion: (() -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self else {
                if let completion { DispatchQueue.main.async(execute: completion) }
                return
            }
            self.servicesByDisplay.removeAll()
            guard PrivateAPIs.shared.hasDDC, !externalDisplayIDs.isEmpty else {
                if let completion { DispatchQueue.main.async(execute: completion) }
                return
            }

            let discovered = Self.discoverExternalAVServices()
            if discovered.isEmpty {
                // Single-display fallback using IOAVServiceCreate(nil).
                if externalDisplayIDs.count == 1,
                   let create = PrivateAPIs.shared.ioAVServiceCreate,
                   let svc = create(kCFAllocatorDefault)?.takeRetainedValue() {
                    self.servicesByDisplay[externalDisplayIDs[0]] = svc
                }
                if let completion { DispatchQueue.main.async(execute: completion) }
                return
            }

            if externalDisplayIDs.count == 1 && discovered.count == 1 {
                self.servicesByDisplay[externalDisplayIDs[0]] = discovered[0].service
                if let completion { DispatchQueue.main.async(execute: completion) }
                return
            }

            var unmatchedDisplayIDs = externalDisplayIDs
            var unmatchedServices = discovered

            // Pass 1: exact match on vendorID, modelID, serialNumber from EDID.
            for displayID in externalDisplayIDs {
                let v = CGDisplayVendorNumber(displayID)
                let m = CGDisplayModelNumber(displayID)
                let s = CGDisplaySerialNumber(displayID)
                if let idx = unmatchedServices.firstIndex(where: {
                    guard let id = $0.edidIdentity else { return false }
                    return id.vendorID == v && id.modelID == m && (id.serialNumber == s || s == 0)
                }) {
                    self.servicesByDisplay[displayID] = unmatchedServices.remove(at: idx).service
                    unmatchedDisplayIDs.removeAll { $0 == displayID }
                }
            }

            // Pass 2: match vendorID and modelID.
            for displayID in Array(unmatchedDisplayIDs) {
                let v = CGDisplayVendorNumber(displayID)
                let m = CGDisplayModelNumber(displayID)
                if let idx = unmatchedServices.firstIndex(where: {
                    guard let id = $0.edidIdentity else { return false }
                    return id.vendorID == v && id.modelID == m
                }) {
                    self.servicesByDisplay[displayID] = unmatchedServices.remove(at: idx).service
                    unmatchedDisplayIDs.removeAll { $0 == displayID }
                }
            }

            // Pass 3: pair remaining in order as fallback.
            for (displayID, entry) in zip(unmatchedDisplayIDs, unmatchedServices) {
                self.servicesByDisplay[displayID] = entry.service
            }

            if let completion {
                DispatchQueue.main.async(execute: completion)
            }
        }
    }

    public func readVCP(displayID: CGDirectDisplayID, vcp: UInt8, completion: @escaping (VCPValue?) -> Void) {
        queue.async { [weak self] in
            guard let self else {
                completion(nil)
                return
            }
            let result = self.readVCPSync(displayID: displayID, vcp: vcp)
            if let result {
                self.maxValues[VCPKey(displayID: displayID, vcp: vcp)] = result.max
            }
            completion(result)
        }
    }

    public func maxValue(displayID: CGDirectDisplayID, vcp: UInt8) -> UInt16 {
        queue.sync {
            maxValues[VCPKey(displayID: displayID, vcp: vcp)] ?? 100
        }
    }

    /// Writes a normalized `[0, 1]` VCP value with 50ms per-(display, vcp) coalescing so slider drags stay smooth.
    public func writeNormalizedVCP(displayID: CGDirectDisplayID, vcp: UInt8, normalized: Double, immediate: Bool = false) {
        let clamped = max(0, min(1, normalized))
        queue.async { [weak self] in
            guard let self else { return }
            let key = VCPKey(displayID: displayID, vcp: vcp)
            let maxVal = self.maxValues[key] ?? 100
            let raw = UInt16((clamped * Double(maxVal)).rounded())
            self.enqueueWrite(key: key, value: raw, immediate: immediate)
        }
    }

    public func writeRawVCP(displayID: CGDirectDisplayID, vcp: UInt8, value: UInt16, immediate: Bool = true) {
        queue.async { [weak self] in
            guard let self else { return }
            let key = VCPKey(displayID: displayID, vcp: vcp)
            self.enqueueWrite(key: key, value: value, immediate: immediate)
        }
    }

    private func enqueueWrite(key: VCPKey, value: UInt16, immediate: Bool) {
        pendingWrites[key] = value
        scheduledFlush[key]?.cancel()

        if immediate {
            scheduledFlush[key] = nil
            flushWrite(key: key)
            return
        }

        let work = DispatchWorkItem { [weak self] in
            self?.flushWrite(key: key)
        }
        scheduledFlush[key] = work
        queue.asyncAfter(deadline: .now() + .milliseconds(50), execute: work)
    }

    private func flushWrite(key: VCPKey) {
        guard let value = pendingWrites.removeValue(forKey: key) else { return }
        scheduledFlush[key] = nil
        guard let service = servicesByDisplay[key.displayID],
              let writeI2C = PrivateAPIs.shared.ioAVServiceWriteI2C else { return }

        var packet = DDCProtocol.buildSetVCPPacket(vcp: key.vcp, value: value)
        for attempt in 0..<3 {
            let status = writeI2C(service, DDCProtocol.chipAddress, DDCProtocol.dataAddress, &packet, UInt32(packet.count))
            if status == kIOReturnSuccess {
                return
            }
            if attempt < 2 {
                usleep(20_000)
            }
        }
    }

    private func readVCPSync(displayID: CGDirectDisplayID, vcp: UInt8) -> VCPValue? {
        guard let service = servicesByDisplay[displayID],
              let writeI2C = PrivateAPIs.shared.ioAVServiceWriteI2C,
              let readI2C = PrivateAPIs.shared.ioAVServiceReadI2C else {
            return nil
        }

        var send = DDCProtocol.buildGetVCPPacket(vcp: vcp)
        var recv = [UInt8](repeating: 0, count: 12)

        for attempt in 0..<3 {
            let wr = writeI2C(service, DDCProtocol.chipAddress, DDCProtocol.dataAddress, &send, UInt32(send.count))
            if wr == kIOReturnSuccess {
                usleep(50_000)
                recv.withUnsafeMutableBytes { buf in
                    guard let base = buf.baseAddress else { return }
                    memset(base, 0, buf.count)
                }
                let rd = readI2C(service, DDCProtocol.chipAddress, DDCProtocol.dataAddress, &recv, UInt32(recv.count))
                if rd == kIOReturnSuccess, let parsed = DDCProtocol.parseGetVCPReply(recv, expectedVCP: vcp) {
                    return parsed
                }
            }
            if attempt < 2 {
                usleep(20_000)
            }
        }
        return nil
    }

    private static func discoverExternalAVServices() -> [ServiceEntry] {
        guard let createWithService = PrivateAPIs.shared.ioAVServiceCreateWithService else {
            return []
        }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var results: [ServiceEntry] = []
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }

            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String ?? ""
            guard location == "External" else { continue }

            guard let avService = createWithService(kCFAllocatorDefault, entry)?.takeRetainedValue() else {
                continue
            }

            let edidID = readEDIDIdentity(service: avService)
            results.append(ServiceEntry(service: avService, edidIdentity: edidID))
        }
        return results
    }

    private static func readEDIDIdentity(service: CFTypeRef) -> EDIDIdentity? {
        guard let readI2C = PrivateAPIs.shared.ioAVServiceReadI2C else { return nil }
        var edid = [UInt8](repeating: 0, count: 128)
        let status = readI2C(service, DDCProtocol.edidAddress, 0x00, &edid, UInt32(edid.count))
        guard status == kIOReturnSuccess else { return nil }
        return DDCProtocol.parseEDIDIdentifiers(edid)
    }
}
