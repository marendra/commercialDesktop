import AppKit
import Foundation

/// Monitors in-app user input (no global keyboard monitoring!) for idle lock,
/// plus system sleep, screen lock, user session switch, wake, and foreground transitions.
@MainActor
final class LockLifecycleMonitor {
    private var localEventMonitor: Any?
    private var idleTimer: Timer?
    private var lastActivity = Date()
    private var idleTimeoutSeconds: TimeInterval = 5 * 60
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []

    var onShouldLock: (() -> Void)?
    var onShouldRefreshToday: (() -> Void)?

    func start(idleMinutes: Int) {
        updateIdleTimeout(minutes: idleMinutes)
        recordActivity()

        if localEventMonitor == nil {
            localEventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved]
            ) { [weak self] event in
                self?.recordActivity()
                return event
            }
        }

        if idleTimer == nil {
            idleTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.checkIdle()
                }
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        if workspaceObservers.isEmpty {
            workspaceObservers.append(
                wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.onShouldLock?() }
                }
            )
            workspaceObservers.append(
                wsCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.onShouldLock?() }
                }
            )
            workspaceObservers.append(
                wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.onShouldLock?()
                        self?.onShouldRefreshToday?()
                    }
                }
            )
        }

        let distCenter = DistributedNotificationCenter.default()
        if distributedObservers.isEmpty {
            distributedObservers.append(
                distCenter.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.onShouldLock?() }
                }
            )
        }

        let appCenter = NotificationCenter.default
        if appObservers.isEmpty {
            appObservers.append(
                appCenter.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.onShouldRefreshToday?() }
                }
            )
        }
    }

    func updateIdleTimeout(minutes: Int) {
        idleTimeoutSeconds = TimeInterval(max(1, minutes) * 60)
    }

    func recordActivity() {
        lastActivity = Date()
    }

    private func checkIdle() {
        if Date().timeIntervalSince(lastActivity) >= idleTimeoutSeconds {
            onShouldLock?()
        }
    }

    func stop() {
        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
        idleTimer?.invalidate()
        idleTimer = nil

        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { wsCenter.removeObserver(obs) }
        workspaceObservers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for obs in distributedObservers { distCenter.removeObserver(obs) }
        distributedObservers.removeAll()

        let appCenter = NotificationCenter.default
        for obs in appObservers { appCenter.removeObserver(obs) }
        appObservers.removeAll()
    }
}
