import SwiftUI

struct RootView: View {
    @EnvironmentObject private var session: AppSession
    @ObservedObject private var resumeStore = ResumeStore.shared
    @ObservedObject private var pendingQueue = PendingExportQueue.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var nightModeEnabled = AppearanceSettings.isNightModeEnabled

    /// Foreground, export in flight, or Keep Alive audio playing — keep LAN server + trigger polling.
    private var lanServicesActive: Bool {
        scenePhase == .active
            || session.isExportSessionActive
            || ExportBackgroundKeepAlive.shared.isActive
    }

    private var pausedTabBadge: Int {
        resumeStore.visiblePausedEntries(excludingFileKey: session.activeExportFileKey).count
    }

    private var queuedTabBadge: Int {
        pendingQueue.count
    }

    var body: some View {
        Group {
            if session.credentials != nil {
                TabView(selection: $session.selectedMainTab) {
                    BrowserView()
                        .tabItem {
                            Label("Browse", systemImage: "folder")
                        }
                        .tag(MainTab.browse)

                    QueuedExportsView()
                        .tabItem {
                            Label("Queued", systemImage: "list.bullet")
                        }
                        .badge(queuedTabBadge)
                        .tag(MainTab.queued)

                    PausedExportsView()
                        .tabItem {
                            Label("Paused", systemImage: "pause.circle")
                        }
                        .badge(pausedTabBadge)
                        .tag(MainTab.paused)
                }
            } else {
                AuthView()
            }
        }
        .buttonStyle(.appHaptic)
        .preferredColorScheme(nightModeEnabled ? .dark : .light)
        .background {
            NowPlayingFirstResponderAnchor()
                .frame(width: 0, height: 0)
        }
        .onAppear {
            AppHaptics.prepare()
            nightModeEnabled = AppearanceSettings.isNightModeEnabled
            if scenePhase == .active {
                ExportBackgroundKeepAlive.shared.beginAppForegroundSession()
                LaunchURLOpener.openIfRequested(canQuit: !session.isExportSessionActive)
            }
            syncLANServices()
            if scenePhase == .active { PCloudInbox.shared.scan() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .appearanceNightModeDidChange)) { _ in
            nightModeEnabled = AppearanceSettings.isNightModeEnabled
        }
        .onOpenURL { url in
            // A Hotspot shortcut opened with "thenHome" ended: back to the Home Screen (ReturnHomeLink).
            guard ReturnHomeLink.isReturnHome(url) else { return }
            SearchDebugLog.log("Return home link: shortcut finished")
            Task { @MainActor in
                // Let the app finish becoming active first.
                try? await Task.sleep(nanoseconds: 500_000_000)
                ReturnHomeLink.goHome()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                ExportBackgroundKeepAlive.shared.beginAppForegroundSession()
                LaunchURLOpener.openIfRequested(canQuit: !session.isExportSessionActive)
            }
            syncLANServices()
            if phase == .active {
                PCloudInbox.shared.scan()
                LowStorageNotice.presentIfNeeded()
            }
        }
        .onChange(of: session.isExportSessionActive) { _, _ in
            syncLANServices()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: .exportBackgroundKeepAliveActiveDidChange
            )
        ) { _ in
            syncLANServices()
        }
    }

    private func syncLANServices() {
        if lanServicesActive {
            ExportLANServer.ensureRunning(log: { SearchDebugLog.log("LAN export: \($0)") })
            LANExportTriggerRunner.setAppActive(true, session: session)
        } else {
            ExportLANServer.stop()
            LANExportTriggerRunner.setAppActive(false, session: session)
        }
    }
}
