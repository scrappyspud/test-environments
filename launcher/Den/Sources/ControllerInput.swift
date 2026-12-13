import Foundation
import GameController

/// Lets a Bluetooth controller drive the shelf: left/right to move, A to play,
/// X or Y for details, B to close, Menu for stats.
@MainActor
final class ControllerInput: ObservableObject {
    enum Event { case left, right, up, down, a, b, x, y, menu }

    @Published private(set) var connected = false
    @Published private(set) var controllerName: String?
    /// The home screen's handler. Screens shown on top push their own handler while they're up.
    var onEvent: ((Event) -> Void)?
    private var stack: [(key: String, fn: (Event) -> Void)] = []

    func push(_ key: String, _ fn: @escaping (Event) -> Void) {
        stack.removeAll { $0.key == key }
        stack.append((key, fn))
    }

    func pop(_ key: String) { stack.removeAll { $0.key == key } }

    private var observers: [NSObjectProtocol] = []
    private var lastStickEvent = Date.distantPast

    init() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        observers.append(nc.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        refresh()
    }

    private func refresh() {
        let pads = GCController.controllers().filter { $0.extendedGamepad != nil }
        connected = !pads.isEmpty
        controllerName = pads.first?.vendorName
        for c in pads { attach(c) }
    }

    private func send(_ e: Event) {
        Task { @MainActor in (self.stack.last?.fn ?? self.onEvent)?(e) }
    }

    private func attach(_ c: GCController) {
        guard let pad = c.extendedGamepad else { return }
        func on(_ button: GCControllerButtonInput, _ e: Event) {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed { Task { @MainActor in self?.send(e) } }
            }
        }
        on(pad.dpad.left, .left)
        on(pad.dpad.right, .right)
        on(pad.dpad.up, .up)
        on(pad.dpad.down, .down)
        on(pad.buttonA, .a)
        on(pad.buttonB, .b)
        on(pad.buttonX, .x)
        on(pad.buttonY, .y)
        on(pad.buttonMenu, .menu)
        pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            Task { @MainActor in self?.stick(x: x, y: y) }
        }
    }

    private func stick(x: Float, y: Float) {
        guard abs(x) > 0.6 || abs(y) > 0.6 else { return }
        guard Date().timeIntervalSince(lastStickEvent) > 0.22 else { return }
        lastStickEvent = Date()
        if abs(x) >= abs(y) { send(x > 0 ? .right : .left) } else { send(y > 0 ? .up : .down) }
    }
}
