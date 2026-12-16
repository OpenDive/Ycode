// The Network inspector over Ycode's link (docs/beta7/b7-netinspect.md): the
// Linux IDE reads a device's capture and writes its mock rules on the host
// that runs the device, through the `net` operation. A request carries the
// device, "<action>:<file>" in `app`, the read offset in `size` and a
// written file's bytes (base64) in `from`; the answer's `message` holds the
// bytes read (base64). Only the files of the device's net directory
// (NetLinkFiles.isAllowed) are reachable.

import Foundation
import YcodeSimFeatures

extension SimHostService {
    /// Answers a `net` request.
    func netRequest(_ req: LinkRequest) -> LinkResponse {
        guard let device = req.device, isSafeName(device) else { return .failure("net needs a device") }
        guard let spec = req.app, let colon = spec.firstIndex(of: ":") else { return .failure("net needs <action>:<file>") }
        let action = String(spec[..<colon]), name = String(spec[spec.index(after: colon)...])
        guard NetLinkFiles.isAllowed(name) else { return .failure("not a Network inspector file: \(name)") }
        let payload = req.from.flatMap { Data(base64Encoded: $0) }
        do {
            let data = try NetLinkFiles.handle(action: action, name: name, offset: max(0, req.size ?? 0), payload: payload,
                                               device: config.devicesDirectory + "/" + device)
            return LinkResponse(ok: true, message: data.base64EncodedString())
        } catch {
            return .failure("\(error)")
        }
    }
}

/// A device's net directory on a paired host, over the link.
public struct LinkNetAccess: NetDeviceAccess {
    public var host: LinkHost
    public var device: String
    public var title: String { host.name }

    public init(host: LinkHost, device: String) {
        self.host = host
        self.device = device
    }

    func call(_ action: String, _ name: String, offset: Int = 0, payload: Data? = nil) throws -> Data {
        if let payload, payload.count > NetLinkFiles.readLimit {
            throw NetStoreError("\(name) is larger than \(NetLinkFiles.readLimit >> 10) KB, the link's limit for one file")
        }
        let c = try LinkClient().control(host)
        defer { c.close() }
        let r = try c.request(LinkRequest(op: "net", device: device, app: action + ":" + name, size: offset, from: payload?.base64EncodedString()))
        guard r.ok else { throw NetStoreError(r.error ?? "the host refused the request") }
        return r.message.flatMap { Data(base64Encoded: $0) } ?? Data()
    }

    public func read(_ name: String, from offset: Int) throws -> Data {
        var out = Data()
        while true {
            let part = try call("read", name, offset: offset + out.count)
            out += part
            if part.count < NetLinkFiles.readLimit { return out }
        }
    }

    public func write(_ name: String, _ data: Data) throws { _ = try call("write", name, payload: data) }
    public func remove(_ name: String) throws { _ = try call("remove", name) }
    public func exists(_ name: String) throws -> Bool { String(decoding: try call("exists", name), as: UTF8.self) == "1" }
}
