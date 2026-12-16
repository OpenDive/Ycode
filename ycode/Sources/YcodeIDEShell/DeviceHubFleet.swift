import Foundation
import Observation
import YcodeSimControl

/// Device Hub's fleet operations on Linux (docs/beta7/b7-pool.md §6): the
/// Pools section and a device's Pause/Resume, Save State…, Restore State,
/// Resource Limits… and Return to Pool, on the hosts `ycrun` knows. The
/// items, rows and texts are `FleetHubText`'s, as on macOS; the work is
/// `FleetHub`'s, off the main thread. The hosts are read every 5 seconds
/// while the Pools section shows.
@MainActor
@Observable
public final class DeviceHubFleet {
    public static let shared = DeviceHubFleet()

    /// Each host's last read, by the hub's host name.
    public private(set) var snapshots: [String: FleetHubSnapshot] = [:]
    /// Something is in flight (the section shows a spinner).
    public private(set) var busy = false
    /// The banner of the last action (the hub's banner shows it too).
    public private(set) var message: String?
    /// The Save State… sheet's device, and the Resource Limits… sheet's.
    public var savingDevice: DeviceHubDevice?
    public var limitsDevice: DeviceHubDevice?
    @ObservationIgnored public var environment = YcrunEnvironment()
    /// The hubs' work per host (nil: read the hosts `ycrun` knows).
    @ObservationIgnored public var hubs: (() -> [FleetHub])?
    @ObservationIgnored private var poller: Task<Void, Never>?
    /// The hosts as last read (their devices come from the IDE's settings, no command).
    @ObservationIgnored private var hubsByHost: [String: FleetHub] = [:]
    @ObservationIgnored public private(set) var task: Task<Void, Never>?
    /// Where action outcomes go besides `message` (the hub's banner).
    @ObservationIgnored public var banner: (String) -> Void = { _ in }

    public init() {}

    nonisolated static func readHubs(_ env: YcrunEnvironment) -> [FleetHub] {
        DeviceHubSimHostBackend(environment: env).hostContexts().map { ctx in
            FleetHub(host: FleetHost(env: env, ctx: ctx, placement: ctx.entry.isLocal ? .local : .remote(host: ctx.entry.name)))
        }
    }

    public static func hostName(_ h: FleetHub) -> String { h.host.ctx.entry.isLocal ? "this computer" : h.host.ctx.entry.name }

    public func hub(for host: String) -> FleetHub? { hubsByHost[host] }

    /// Reads every host now (off the main thread).
    @discardableResult
    public func refresh() -> Task<Void, Never> {
        let env = environment, given = hubs?()
        return Task { [weak self] in
            let (list, read) = await Task.detached { () -> ([FleetHub], [FleetHubSnapshot]) in
                let list = given ?? Self.readHubs(env)
                return (list, list.map { $0.snapshot() })
            }.value
            guard let self else { return }
            self.hubsByHost = Dictionary(list.map { (Self.hostName($0), $0) }, uniquingKeysWith: { a, _ in a })
            var all: [String: FleetHubSnapshot] = [:]
            for s in read { all[s.host] = s }
            if all != self.snapshots { self.snapshots = all }
        }
    }

    public func startPolling(interval: Double = 5) {
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh().value
                try? await Task.sleep(nanoseconds: UInt64(interval * 1e9))
            }
        }
    }

    public func stopPolling() {
        poller?.cancel()
        poller = nil
    }

    /// Every host's pools, as the section's rows (host name, row).
    public var poolRows: [(host: String, row: FleetHubText.PoolRow)] {
        snapshots.keys.sorted().flatMap { h in FleetHubText.rows(snapshots[h]!).map { (h, $0) } }
    }

    /// The fleet items of a hub device.
    public func items(for d: DeviceHubDevice) -> [FleetHubText.Item] {
        guard let s = snapshots[d.host], let dev = simDevice(d, s) else { return [] }
        return FleetHubText.items(for: dev, running: d.isRunning || d.state == "booting", snapshot: s)
    }

    /// The `SimDevice` of a hub device, from the host's devices.
    func simDevice(_ d: DeviceHubDevice, _ s: FleetHubSnapshot) -> SimDevice? {
        guard var dev = hub(for: d.host)?.host.ctx.devices.first(where: { $0.name == d.name }) else { return nil }
        dev.state = d.isRunning ? .booted : d.state == "booting" ? .booting : .shutdown
        return dev
    }

    // MARK: Actions

    public func perform(_ a: FleetHubText.Item.Action, on d: DeviceHubDevice, stateName: String? = nil) {
        if a == .saveState && stateName == nil { savingDevice = d; return }
        if a == .limits { limitsDevice = d; return }
        run { [self] in
            guard let hub = self.hub(for: d.host), let dev = self.simDevice(d, FleetHubSnapshot()) else { return (false, "\(d.name) is not on \(d.host) any more") }
            return await Task.detached { hub.perform(a, on: dev, stateName: stateName) }.value
        }
    }

    public func take(pool: String, host: String) {
        run { [self] in
            guard let hub = self.hub(for: host) else { return (false, "\(host) is not set up") }
            return await Task.detached { hub.take(pool) }.value
        }
    }

    public func setLimits(_ l: FleetLimits.DeviceLimits, for d: DeviceHubDevice) {
        limitsDevice = nil
        run { [self] in
            guard let hub = self.hub(for: d.host), let dev = self.simDevice(d, FleetHubSnapshot()) else { return (false, "\(d.name) is not on \(d.host) any more") }
            return await Task.detached { hub.setLimits(l, for: dev) }.value
        }
    }

    public func limits(of d: DeviceHubDevice) -> FleetLimits.DeviceLimits {
        guard let s = snapshots[d.host], let dev = simDevice(d, s) else { return .init() }
        return s.limits(dev.directory)
    }

    public func limitsSummary(of d: DeviceHubDevice) -> String {
        guard let s = snapshots[d.host], let dev = simDevice(d, s) else { return d.name }
        return FleetHubText.limitsSummary(dev, s)
    }

    private func run(_ work: @escaping @MainActor () async -> (Bool, String)) {
        busy = true
        task = Task { [weak self] in
            let (_, text) = await work()
            guard let self else { return }
            self.busy = false
            if !text.isEmpty {
                self.message = text
                self.banner(text)
            }
            await self.refresh().value
        }
    }
}
