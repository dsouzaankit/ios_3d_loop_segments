import SwiftUI

struct ExportView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var network = NetworkPathMonitor()
    @ObservedObject private var resumeStore = ResumeStore.shared
    let item: WebDAVItem
    var autoStartExport: Bool = false
    var autoStartSeekMs: Int64 = 0

    @State private var seekMs: Int64 = 0
    @State private var status = ""
    @State private var errorMessage: String?
    @State private var logHint = ""
    @State private var liveLogTail = ""
    @State private var lanIPURL: String?
    @State private var copiedLANURL = false
    @State private var showLANPageSheet = false
    @State private var clearMediaAcknowledged = false
    @State private var clearMediaAckTrigger = 0
    @State private var clearLogsAcknowledged = false
    @State private var clearLogsAckTrigger = 0
    @State private var trimMediaAcknowledged = false
    @State private var trimMediaAckTrigger = 0
    @State private var prefetchCutoffMbps = ExportLANServer.backgroundPrefetchCutoffMbps
    @State private var hlsTranscodeCutoffMultiplier = PCloudHLSLink.transcodeCutoffMultiplier
    @State private var vanillaDownloadBackup = VanillaWebDAVDownload.isBackupEnabled
    @State private var exportAutoPauseMinutes = ExportAutoPauseSettings.timeoutMinutes
    @State private var storageTargetGB = ExportStorageSettings.targetFreeGB
    @State private var storageAutoClear = ExportStorageSettings.isAutoClearEnabled
    @State private var exportKeepAliveEnabled = ExportKeepAliveSettings.isEnabled
    @State private var exportKeepAliveTimeoutHours = ExportKeepAliveSettings.timeoutHours
    @State private var exportKeepAlivePreferControls = ExportKeepAliveSettings.preferLockScreenControls
    @State private var nightModeEnabled = AppearanceSettings.isNightModeEnabled
    @State private var alternateExportSource = AlternateExportFileSource.stored
    @State private var alternateExportBusy = false
    @State private var showAlternateFilePicker = false
    @State private var switchExportTarget: ExportSwitchTarget?
    @State private var didAutoStartExport = false
    @State private var lanPassword = LANPasswordStore.current
    /// Read after `lanPassword`, which loads it (declaration order).
    @State private var lanPasswordSaved = LANPasswordStore.isSaved
    @State private var copiedLANPassword = false
    @State private var showSetLANPassword = false
    @State private var showNewLANPasswordConfirm = false
    @State private var lanPasswordDraft = ""
    @State private var lanPasswordError: String?

    /// LAN WebDAV login (user `admin`, per-install password from the Keychain).
    @ViewBuilder private var lanPasswordRows: some View {
        LabeledContent("WebDAV login") {
            Text("\(ExportLANServer.lanWebDAVUsername) / \(lanPassword)")
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
        }
        Button(copiedLANPassword ? "Copied" : "Copy password") {
            UIPasteboard.general.string = lanPassword
            copiedLANPassword = true
        }
        Button("Set password…") {
            lanPasswordDraft = ""
            lanPasswordError = nil
            showSetLANPassword = true
        }
        .alert("Set LAN password", isPresented: $showSetLANPassword) {
            TextField("Password", text: $lanPasswordDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save") {
                if let problem = LANPasswordStore.set(lanPasswordDraft) {
                    lanPasswordError = problem
                } else {
                    lanPassword = LANPasswordStore.current
                    lanPasswordSaved = LANPasswordStore.isSaved
                    copiedLANPassword = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(LANPasswordStore.minimumLength)–\(LANPasswordStore.maximumLength) characters. Update the PC json, Skybox and rclone afterwards.")
        }
        Button("New random password", role: .destructive) {
            showNewLANPasswordConfirm = true
        }
        .confirmationDialog("Replace the LAN password?", isPresented: $showNewLANPasswordConfirm, titleVisibility: .visible) {
            Button("Replace", role: .destructive) {
                if let fresh = LANPasswordStore.regenerate() {
                    lanPassword = fresh
                    lanPasswordSaved = LANPasswordStore.isSaved
                    lanPasswordError = nil
                    copiedLANPassword = false
                } else {
                    lanPasswordError = "could not save a new one to the Keychain; the old password is kept."
                }
            }
        } message: {
            Text("Skybox, rclone, the PC json and saved browser logins stop working until you enter the new one.")
        }
        if let lanPasswordError {
            Text("Password not saved: \(lanPasswordError)")
                .font(.footnote)
                .foregroundStyle(.red)
        }
        if lanPasswordSaved {
            Text("Kept in this phone's Keychain; it stays the same across launches and updates. Put it in windows/loop-segments-windows.json (webdavPassword), Skybox and rclone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            // Audit A9: the Keychain could not be read or saved, so this one ends when the app quits.
            Text("Not saved: the Keychain can't be used right now, so this password only lasts until the app quits. Don't put it in Skybox, rclone or the PC json; quit and reopen the app to try again.")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
    }

    var body: some View {
        Form {
            exportControlsSection
            exportAutoPauseSection
            exportStorageSection
            keepAliveSection
            appearanceSection
            Section("File") {
                Text(item.name)
                Text(item.href).font(.caption).foregroundStyle(.secondary)
            }
            randomExportTriggerSection
            exportsFolderSection
            Section("LAN export") {
                Toggle(ExportLANServer.lanServerToggleTitle, isOn: Binding(
                    get: { ExportLANServer.isEnabled },
                    set: { enabled in
                        ExportLANServer.isEnabled = enabled
                        if enabled {
                            prefetchCutoffMbps = ExportLANServer.backgroundPrefetchCutoffMbps
                            ExportLANServer.ensureRunning(log: { SearchDebugLog.log("LAN export: \($0)") })
                        } else {
                            ExportLANServer.stop(log: nil)
                            lanIPURL = nil
                        }
                    }
                ))
                if ExportLANServer.isEnabled {
                    Picker(
                        "60s segments when at/above",
                        selection: $prefetchCutoffMbps
                    ) {
                        ForEach(ExportLANServer.backgroundPrefetchCutoffOptions, id: \.self) { mbps in
                            Text(ExportLANServer.prefetchCutoffOptionLabel(mbps: mbps))
                                .tag(mbps)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(session.isExportSessionActive)
                    .onChange(of: prefetchCutoffMbps) { _, newValue in
                        ExportLANServer.backgroundPrefetchCutoffMbps = newValue
                    }
                    .onAppear {
                        prefetchCutoffMbps = ExportLANServer.backgroundPrefetchCutoffMbps
                    }
                    if session.isExportSessionActive {
                        Text("Cutoff locked while export is running.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text(
                        "Below the Mbps cutoff: LAN preload or full-file download only. At or above: 60s segments when the codec allows."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Turn on to share pcld_ios_media on port 8765 and set the Mbps segment cutoff (default 35 Mbps).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("Same Wi‑Fi as the device playing or controlling export. Use the LAN IP below. On some routers the phone is also reachable as http://iphone:8765/. .local names don't work from Quest, and often not from PCs.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let lanIPURL {
                    LabeledContent("LAN IP") {
                        Text(lanIPURL)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    Button(copiedLANURL ? "Copied" : "Copy LAN URL") {
                        UIPasteboard.general.string = lanIPURL
                        copiedLANURL = true
                    }
                } else if ExportLANServer.isEnabled {
                    Text("No Wi‑Fi IPv4 address — connect to Wi‑Fi on the same network as the LAN client.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if ExportLANServer.isEnabled {
                    let localhostURL = "http://localhost:\(String(ExportLANServer.defaultPort))/"
                    LabeledContent("On this phone") {
                        Text(localhostURL)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    Button("Open LAN page in app") {
                        showLANPageSheet = true
                    }
                }
                lanPasswordRows
                Text("PC: windows/rclone/Mount-PhoneL.cmd (or Mount-LoopSegmentsRclone.ps1) maps pcld_ios_media/ over Wi‑Fi; use the LAN IP above.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(inProgressLANFootnote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Toggle("Full WebDAV download", isOn: $vanillaDownloadBackup)
                    .disabled(session.isExportSessionActive)
                    .onChange(of: vanillaDownloadBackup) { _, enabled in
                        VanillaWebDAVDownload.isBackupEnabled = enabled
                    }
                    .onAppear { vanillaDownloadBackup = VanillaWebDAVDownload.isBackupEnabled }
                Text(
                    "When sparse export cannot start, copy the whole file to pcld_ios_media/_vanilla_download.<ext>. Visible on LAN while downloading; reliable for WMV/MKV and similar."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("LAN page (`http://<phone-ip>:8765/`) can browse pCloud and start, pause, or stop export.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                DisclosureGroup("Advanced fallback") {
                    Picker(
                        "pCloud HLS threshold",
                        selection: $hlsTranscodeCutoffMultiplier
                    ) {
                        ForEach(PCloudHLSLink.transcodeCutoffMultipliers, id: \.self) { mult in
                            Text(PCloudHLSLink.transcodeCutoffOptionLabel(multiplier: mult))
                                .tag(mult)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(session.isExportSessionActive)
                    .onChange(of: hlsTranscodeCutoffMultiplier) { _, newValue in
                        PCloudHLSLink.transcodeCutoffMultiplier = newValue
                    }
                    .onAppear {
                        hlsTranscodeCutoffMultiplier = PCloudHLSLink.transcodeCutoffMultiplier
                    }
                    if session.isExportSessionActive {
                        Text("Locked while export is running.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text(
                        "Optional last resort if WebDAV probe fails and full download is off. Needs pCloud API token; often unavailable — prefer full WebDAV download or sparse _working on LAN."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Network (pCloud)") {
                Text(network.interfaceLabel)
                if network.usesCellular {
                    Text("pCloud uses cellular — connection drops retry automatically (up to ~2 min). “Network connection lost” usually recovers; try seek 0 min.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("Tip: Settings → Cellular → Loop Segments → On to use pCloud over cellular.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Output files") {
                Text("Logs + media (LAN only): Application Support/\(ExportPaths.mediaExportFolderName)/")
                    .font(.caption)
                Text("Files app: Documents/Exports/ may be empty; active media/logs are under pcld_ios_media and served on LAN.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("Segments: pcld_ios_media/loop/op_00|01.mp4")
                Text("Working copy: pcld_ios_media/_working.mp4 (sparse while export runs)")
                Text(logHint.isEmpty ? "Logs: pcld_ios_media/logs/export_latest.txt" : logHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !liveLogTail.isEmpty {
                    Text(liveLogTail)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Export")
        .safeAreaInset(edge: .top, spacing: 0) {
            if session.isExportActive(for: item) {
                let resume = resumeStore.resumeStatus(for: item)
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Exporting")
                            .font(.subheadline.weight(.semibold))
                        Text(ResumeTimeFormat.formatMs(resume.effectiveMs))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.16))
            }
        }
        .navigationDestination(item: $switchExportTarget) { target in
            ExportView(
                item: target.item,
                autoStartExport: target.autoStart,
                autoStartSeekMs: target.seekMs
            )
        }
        .sheet(isPresented: $showLANPageSheet) {
            if let url = URL(string: "http://localhost:\(String(ExportLANServer.defaultPort))/") {
                LANPageSheet(url: url)
            }
        }
        .sheet(isPresented: $showAlternateFilePicker) {
            AlternateExportFileSheet(
                currentItem: item,
                folderPath: nil,
                source: alternateExportSource
            ) { picked in
                beginExportOnDifferentFile(picked, autoStart: true, seekMs: 0)
            }
        }
        .onAppear {
            ExportAutoLockCoordinator.setExportPageVisible(true)
            applyForegroundResume()
            triggerAutoStartExportIfNeeded()
        }
        .onDisappear {
            ExportAutoLockCoordinator.setExportPageVisible(false)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                ExportAutoLockCoordinator.setExportPageVisible(true)
                applyForegroundResume()
            case .inactive, .background:
                ExportAutoLockCoordinator.setExportPageVisible(false)
            @unknown default:
                break
            }
        }
        .task(id: ExportLANServer.isEnabled) {
            guard ExportLANServer.isEnabled else {
                lanIPURL = nil
                return
            }
            ExportLANServer.ensureRunning(log: { SearchDebugLog.log("LAN export: \($0)") })
            while ExportLANServer.isEnabled, !Task.isCancelled {
                if session.isExportSessionActive {
                    refreshLogFromDisk()
                }
                lanIPURL = ExportLANServer.displayLANURLs.ip
                try? await Task.sleep(for: .seconds(2))
            }
            if !ExportLANServer.isEnabled {
                lanIPURL = nil
            }
        }
        .alert("Error", isPresented: .constant(errorMessage != nil)) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var inProgressLANFootnote: String {
        if ExportPlaybackState.shared.usesVanillaDownloadForLAN() {
            let path = ExportPlaybackState.shared.vanillaLANRelativePath()
            return "In-progress: full download → \(path). Segments: pcld_ios_media/loop/op_*.mp4 when export runs."
        }
        if ExportPlaybackState.shared.usesPCloudTranscodedWorkingForLAN() {
            return "In-progress: pCloud transcode → pcld_ios_media/_working_pcloud_transcode.mp4 (not the original file). Segments: loop/op_*.mp4"
        }
        return "In-progress: index → plain _working link (WebDAV) or browser #t= when seek>0. Segments: pcld_ios_media/loop/op_*.mp4"
    }

    @ViewBuilder
    private var exportAutoPauseSection: some View {
        Section {
            Picker("Pause export after", selection: $exportAutoPauseMinutes) {
                ForEach(ExportAutoPauseSettings.timeoutOptionsMinutes, id: \.self) { minutes in
                    Text(ExportAutoPauseSettings.optionLabel(minutes: minutes))
                        .tag(minutes)
                }
            }
            .pickerStyle(.menu)
            .disabled(session.isExportSessionActive)
            .onChange(of: exportAutoPauseMinutes) { _, minutes in
                ExportAutoPauseSettings.timeoutMinutes = minutes
            }
            if session.isExportSessionActive {
                Text("Locked while export is running — applies to the next run.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Auto-pause")
        } footer: {
            Text(
                "While export runs, automatically pauses at the checkpoint after this duration (default 2 hours). " +
                    "Does not stop or archive — tap Start export to resume. Log line: Auto-pause: … in export_latest.txt."
            )
            .font(.footnote)
        }
    }

    @ViewBuilder
    private var exportStorageSection: some View {
        Section {
            Stepper(value: $storageTargetGB, in: ExportStorageSettings.targetFreeGBRange) {
                LabeledContent("Keep free", value: "\(storageTargetGB) GB")
            }
            .onChange(of: storageTargetGB) { _, gb in
                ExportStorageSettings.targetFreeGB = gb
            }
            Toggle("Clear oldest exports automatically", isOn: $storageAutoClear)
                .onChange(of: storageAutoClear) { _, enabled in
                    ExportStorageSettings.isAutoClearEnabled = enabled
                    // Without clearing, a locked phone can only learn about a pause this way.
                    if !enabled { LowStorageNotice.requestNotificationPermission() }
                }
            if let free = ExportDiskSpace.freeBytes() {
                LabeledContent("Free now", value: ExportDiskSpace.sizeText(free))
            }
        } header: {
            Text("Storage")
        } footer: {
            Text(
                storageAutoClear
                    ? "When less than this is free, exports delete the oldest archived or partly downloaded exports for good, "
                        + "until enough is free. Deleted files are listed in export_latest.txt. Files played over LAN in the last 10 minutes are kept."
                    : "When less than this is free, exports pause and you get a message. Nothing is deleted."
            )
            .font(.footnote)
        }
    }

    @ViewBuilder
    private var appearanceSection: some View {
        Section("Appearance") {
            Toggle("Night mode", isOn: $nightModeEnabled)
                .onAppear {
                    nightModeEnabled = AppearanceSettings.isNightModeEnabled
                }
                .onChange(of: nightModeEnabled) { _, enabled in
                    AppearanceSettings.isNightModeEnabled = enabled
                }
            Text("Defaults to night mode. Same preference seeds the LAN page; the PC browser can still override with its own Day/Night control.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var keepAliveSection: some View {
        Section("Keep Alive") {
            Toggle("Keep Alive (lock screen)", isOn: $exportKeepAliveEnabled)
                .onAppear {
                    if exportKeepAliveEnabled {
                        ExportBackgroundKeepAlive.shared.prepareAudioSessionIfEnabled()
                    }
                }
                .onChange(of: exportKeepAliveEnabled) { _, enabled in
                    ExportKeepAliveSettings.isEnabled = enabled
                    if enabled {
                        ExportBackgroundKeepAlive.shared.prepareAudioSessionIfEnabled()
                        if session.isExportActive(for: item) {
                            ExportBackgroundKeepAlive.shared.startIfEnabled(exportTitle: item.name)
                        } else {
                            ExportBackgroundKeepAlive.shared.beginAppForegroundSession()
                        }
                    } else {
                        ExportBackgroundKeepAlive.shared.stopForUserSettingOff()
                    }
                }
            if exportKeepAliveEnabled {
                Toggle("Prefer lock screen controls (stops other audio)", isOn: $exportKeepAlivePreferControls)
                    .onChange(of: exportKeepAlivePreferControls) { _, enabled in
                        ExportKeepAliveSettings.preferLockScreenControls = enabled
                        ExportBackgroundKeepAlive.shared.prepareAudioSessionIfEnabled()
                        if session.isExportActive(for: item) {
                            ExportBackgroundKeepAlive.shared.startIfEnabled(exportTitle: item.name)
                        } else if ExportBackgroundKeepAlive.shared.isActive {
                            ExportBackgroundKeepAlive.shared.beginAppForegroundSession()
                        }
                    }
                Picker("Keep Alive duration", selection: $exportKeepAliveTimeoutHours) {
                    ForEach(ExportKeepAliveSettings.timeoutOptions, id: \.hours) { option in
                        Text(option.label).tag(option.hours)
                    }
                }
                .onChange(of: exportKeepAliveTimeoutHours) { _, hours in
                    ExportKeepAliveSettings.timeoutHours = hours
                }
                Text(
                    exportKeepAlivePreferControls
                        ? "Exclusive lock screen: Keep Alive card and Play/Pause control the loop (may stop other audio). 60 minutes when foregrounded (resets on return) and after export stops."
                        : "Mix mode (default): plays alongside other audio. 60 minutes when foregrounded (resets on return) and after export stops; lock the phone to keep LAN alive. Reclaims Now Playing after other apps stop."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                if ExportBackgroundKeepAlive.shared.isActive {
                    Text(
                        exportKeepAlivePreferControls
                            ? "Keep Alive is playing — lock the phone to see Now Playing."
                            : "Keep Alive is playing — lock the phone (Now Playing card may appear after other apps stop)."
                    )
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if session.isExportActive(for: item),
                          let err = ExportBackgroundKeepAlive.shared.lastStartError {
                    Text("Keep Alive failed: \(err)")
                        .font(.footnote)
                        .foregroundStyle(.red)
                } else if exportKeepAliveEnabled {
                    Text("Opens the app or return to it to start the 60-minute loop. For export, tap Start export — then you can lock the phone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(
                    "Without Keep Alive, keep the app in the foreground; locking or backgrounding can stop export."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Text("Screen stays on while Loop Segments is open in the foreground.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var randomExportTriggerSection: some View {
        Section("Export another file") {
            alternateExportControls
        }
    }

    @ViewBuilder
    private var alternateExportControls: some View {
        Picker("Random pool", selection: $alternateExportSource) {
            ForEach(AlternateExportFileSource.allCases) { source in
                Text(source.label).tag(source)
            }
        }
        .pickerStyle(.menu)
        .disabled(alternateExportBusy)
        .onChange(of: alternateExportSource) { _, newValue in
            AlternateExportFileSource.stored = newValue
        }

        if session.isExportSessionActive, !session.isExportActive(for: item) {
            Text("Starting another file pauses the current export and archives its root media.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }

        Button {
            Task { await exportRandomFile() }
        } label: {
            if alternateExportBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Choosing…")
                }
            } else {
                Label("Export random file", systemImage: "shuffle")
            }
        }
        .disabled(alternateExportBusy || session.isExportActive(for: item))

        Button {
            showAlternateFilePicker = true
        } label: {
            Label("Choose file…", systemImage: "film.stack")
        }
        .disabled(alternateExportBusy || session.isExportActive(for: item))

        Text(
            "Opens export for another video at 0:00 — random from the pool above, or pick from the list. " +
                "Same folder = parent of this file on pCloud. Bookmarks = folders saved in Browse. " +
                "If an export is already running, it is paused and archived first."
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var exportControlsSection: some View {
        let resume = resumeStore.resumeStatus(for: item)
        let isThisFileExporting = session.isExportActive(for: item)

        Section {
            if isThisFileExporting {
                Label("Export in progress", systemImage: "arrow.down.circle")
                    .foregroundStyle(.orange)
                LabeledContent("Current position") {
                    Text(ResumeTimeFormat.formatMs(resume.effectiveMs))
                        .monospacedDigit()
                }
            } else if resume.isPaused, !isThisFileExporting {
                Label("Export paused", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange)
                Text("Checkpoint saved. Tap Start export to continue — segments and _working.mp4 stay on the phone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if let completedAt = resume.completedAt {
                Label("Export complete", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Reached end of file \(ResumeTimeFormat.relative(completedAt)). Start export runs it again from Start at.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if resume.effectiveMs > 0 {
                Label("Saved resume point", systemImage: "clock.arrow.circlepath")
                    .foregroundStyle(.secondary)
                Text("Last export stopped before the end of the file. You can continue from this time or pick a preset.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Start from the beginning or pick a preset below.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Start at") {
                Text(ResumeTimeFormat.formatMs(seekMs))
                    .font(.body.monospacedDigit())
            }

            if resume.savedSeekMs > 0, resume.savedSeekMs != seekMs || resume.isPaused {
                LabeledContent("Last finished at") {
                    Text(ResumeTimeFormat.formatMs(resume.savedSeekMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if let checkpoint = resume.checkpointMs, checkpoint > 0 {
                LabeledContent(resume.isPaused ? "Checkpoint" : "Last checkpoint") {
                    Text(ResumeTimeFormat.formatMs(checkpoint))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(resume.isPaused ? .orange : .secondary)
                }
            }
            if let updated = resume.updatedAt {
                LabeledContent("Updated") {
                    Text(ResumeTimeFormat.relative(updated))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(SeekPreset.allCases) { preset in
                        Button(preset.label) {
                            seekMs = preset.seekMs
                            resumeStore.saveSeekMs(seekMs, for: item)
                            syncLANResumeHintFromStore()
                        }
                        .buttonStyle(.hapticBordered)
                    }
                }
            }

            if resume.hasResumePoint, !session.isExportSessionActive {
                Button("Reset to 0:00", role: .destructive) {
                    resumeStore.clearResume(for: item)
                    seekMs = 0
                    status = "Resume cleared — next export starts at 0:00"
                }
            }

            Button(
                isThisFileExporting
                    ? "Exporting…"
                    : resume.isPaused
                        ? (session.isExportSessionActive
                            ? "Resume export (pauses current)"
                            : "Resume export")
                        : (session.isExportSessionActive
                            ? "Start export (pauses current)"
                            : "Start export")
            ) {
                session.runExportUITask { await startExport() }
            }
            .buttonStyle(.hapticBordered)
            .disabled(isThisFileExporting)

            if isThisFileExporting {
                Button("Pause") {
                    session.pauseExport()
                    status = "Paused — tap Start export to continue from checkpoint"
                }
                .buttonStyle(.hapticBordered)
                Button("Stop", role: .destructive) {
                    session.cancelExport()
                    status = "Stopping…"
                }
            }
        } header: {
            Text("Export")
        } footer: {
            Text(
                "Pause keeps checkpoint, _working.mp4, and loop/ segments. Stop clears paused state, removes loop/ segments, " +
                    "and moves _working/vanilla/transcode copies into archive/. Starting a different export while one runs " +
                    "pauses the current run and archives root media. Clear media deletes active + all archive/ " +
                    "videos (stamped and unstamped) + leftover root videos (keeps archive/*.ps1; not logs)."
            )
                .font(.footnote)
        }
    }

    private var exportsFolderSection: some View {
        Section("Exports folder") {
            Button {
                if clearExportMedia() {
                    acknowledgeClearMediaTap()
                }
            } label: {
                Label(
                    clearMediaAcknowledged ? "Cleared" : "Clear media",
                    systemImage: clearMediaAcknowledged ? "checkmark.circle.fill" : "film"
                )
            }
            .disabled(session.isExportSessionActive)
            .foregroundStyle(clearMediaAcknowledged ? .green : Color.red)
            .sensoryFeedback(.success, trigger: clearMediaAckTrigger)
            Button {
                clearExportLogs()
                acknowledgeClearLogsTap()
            } label: {
                Label(
                    clearLogsAcknowledged ? "Cleared" : "Clear logs",
                    systemImage: clearLogsAcknowledged ? "checkmark.circle.fill" : "doc.text"
                )
            }
            .disabled(session.isExportSessionActive)
            .foregroundStyle(clearLogsAcknowledged ? .green : Color.red)
            .sensoryFeedback(.success, trigger: clearLogsAckTrigger)
            Button {
                trimExportMediaKeepingRecent()
                acknowledgeTrimMediaTap()
            } label: {
                Label(
                    trimMediaAcknowledged ? "Trimmed" : "Trim media (keep last 2)",
                    systemImage: trimMediaAcknowledged ? "checkmark.circle.fill" : "externaldrive.fill"
                )
            }
            .disabled(session.isExportSessionActive)
            .foregroundStyle(trimMediaAcknowledged ? .green : Color.orange)
            .sensoryFeedback(.success, trigger: trimMediaAckTrigger)
            Text(
                "Active: loop/op_00|01.mp4, _working.mp4, _vanilla_download.*. Archive: pCloud basename[_3D_*]<time>. Finish copies to archive/; root stays on LAN. Stop/new export moves to archive/. " +
                    "10 timestamp batches; loop/ not archived. Trim keeps 2. Clear wipes active + archive/ videos (keeps .ps1)."
            )
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func syncLANResumeHintFromStore() {
        guard FileManager.default.fileExists(atPath: ExportPaths.workingSourceURL.path) else { return }
        WorkingSourceSparseCatalog.refreshPlaybackState(for: ExportPaths.workingSourceURL)
    }

    /// `Start at` uses this field; live export position is shown separately via `resume.effectiveMs`.
    private func syncSeekFromStore() {
        let resume = resumeStore.resumeStatus(for: item)
        seekMs = resume.isPaused ? resume.effectiveMs : resume.savedSeekMs
    }

    private func applyForegroundResume() {
        let resume = resumeStore.resumeStatus(for: item)
        syncLANResumeHintFromStore()
        if session.isExportActive(for: item) {
            if status.isEmpty || status.hasPrefix("Export paused") {
                status = "Export running — logs refresh while app is open"
            }
        } else {
            syncSeekFromStore()
            if resume.isPaused, !session.isExportActive(for: item) {
                status = "Export paused — continue from \(ResumeTimeFormat.formatMs(seekMs)) (tap Start export)"
            } else if resume.savedSeekMs > 0, status.isEmpty {
                status = "Will start from \(ResumeTimeFormat.formatMs(seekMs))"
            }
        }
        refreshLogFromDisk()
        refreshLogHint()
        ExportLANServer.ensureRunning(log: { SearchDebugLog.log("LAN export: \($0)") })
        if FileManager.default.fileExists(atPath: ExportPaths.workingSourceURL.path) {
            WorkingSourceSparseCatalog.refreshPlaybackState(for: ExportPaths.workingSourceURL)
        }
        lanIPURL = ExportLANServer.displayLANURLs.ip
    }

    @discardableResult
    private func clearExportMedia() -> Bool {
        guard !session.isExportSessionActive else { return false }
        let count = session.clearExportMedia(referenceItem: item)
        liveLogTail = ""
        status = count > 0 ? "Cleared \(count) media file(s) from Exports" : "No media files in Exports (paused queue cleared)"
        refreshLogHint()
        return true
    }

    private func clearExportLogs() {
        guard !session.isExportSessionActive else { return }
        let count = ExportPaths.clearExportLogs()
        liveLogTail = ""
        status = count > 0 ? "Cleared \(count) log file(s) from Exports" : "No log files in Exports"
        refreshLogHint()
    }

    private func trimExportMediaKeepingRecent() {
        guard !session.isExportSessionActive else { return }
        let count = session.trimExportMediaArchives()
        liveLogTail = ""
        let keep = ExportMediaArchive.manualKeepCount
        let stamps = ExportMediaArchive.collectRetentionStampSuffixes().count
        status = count > 0
            ? "Trimmed archive/ media — kept \(min(stamps, keep)) timestamp batch(es), removed \(count) file(s)"
            : "No retained exports to trim (at or below \(keep) batches in pcld_ios_media/archive/)"
        refreshLogHint()
    }

    private func acknowledgeClearMediaTap() {
        clearMediaAcknowledged = true
        clearMediaAckTrigger += 1
        scheduleClearAcknowledgementReset { clearMediaAcknowledged = false }
    }

    private func acknowledgeClearLogsTap() {
        clearLogsAcknowledged = true
        clearLogsAckTrigger += 1
        scheduleClearAcknowledgementReset { clearLogsAcknowledged = false }
    }

    private func acknowledgeTrimMediaTap() {
        trimMediaAcknowledged = true
        trimMediaAckTrigger += 1
        scheduleClearAcknowledgementReset { trimMediaAcknowledged = false }
    }

    private func scheduleClearAcknowledgementReset(_ reset: @escaping () -> Void) {
        Task {
            try? await Task.sleep(for: .seconds(2))
            await MainActor.run { reset() }
        }
    }

    private func startExport() async {
        status = "Downloading from pCloud; publishing 60s segments as each minute completes…"
        do {
            try await session.startExport(item: item, seekMs: seekMs)
            syncSeekFromStore()
            status = "Done — segments in Exports. LAN :8765 shares media while the LAN server toggle is on."
        } catch SegmentExporterError.paused {
            syncSeekFromStore()
            let resume = resumeStore.resumeStatus(for: item)
            let at = ResumeTimeFormat.formatMs(resume.effectiveMs)
            status = "Paused — tap Start export to continue from \(at)"
        } catch is CancellationError {
            let resume = resumeStore.resumeStatus(for: item)
            if resume.isPaused {
                status = "Paused — tap Start export to continue from \(ResumeTimeFormat.formatMs(resume.effectiveMs))"
            } else {
                status = "Stopped — loop/ removed; working copies archived"
            }
        } catch SegmentExporterError.cancelled {
            status = "Stopped — loop/ removed; working copies archived"
        } catch ExportError.stillStopping {
            errorMessage = ExportError.stillStopping.errorDescription
            status = "Wait for the previous export to finish stopping"
        } catch SegmentExporterError.readerInterrupted {
            errorMessage = "pCloud read was interrupted (not Stop). Try seek 0 min or Wi‑Fi."
            status = "Interrupted — partial segments may be in Exports"
        } catch SegmentExporterError.insufficientDiskSpace {
            // AppSession shows the pop-up (LowStorageNotice).
            syncSeekFromStore()
            status = "Paused — low storage; checkpoint kept"
        } catch {
            errorMessage = error.localizedDescription
            status = "Failed — partial segments kept in Exports"
            syncSeekFromStore()
        }
        refreshLogFromDisk()
        if fileByteCount(ExportPaths.latestLogTextURL) == 0 {
            logHint += " · log empty — check LAN /export_latest.txt"
        }
    }

    private func refreshLogFromDisk() {
        refreshLogHint()
        if let full = try? String(contentsOf: ExportPaths.latestLogTextURL, encoding: .utf8), !full.isEmpty {
            let lines = full.split(separator: "\n", omittingEmptySubsequences: true)
            liveLogTail = lines.suffix(12).joined(separator: "\n")
            return
        }
        if let progress = try? String(contentsOf: ExportPaths.exportProgressURL, encoding: .utf8),
           !progress.isEmpty {
            liveLogTail = progress.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func refreshLogHint() {
        let latest = ExportPaths.latestLogTextURL
        let progress = ExportPaths.exportProgressURL
        let probe = ExportPaths.loopSegmentsOkProbeURL
        let latestBytes = fileByteCount(latest)
        let progressBytes = fileByteCount(progress)
        let probeBytes = fileByteCount(probe)
        let historyCount = ExportPaths.listExportHistoryLogRelativePaths().count
        logHint =
            "pcld_ios_media/logs/export_latest.txt \(latestBytes) B · export_progress \(progressBytes) B · " +
            "\(historyCount) saved run(s) · loop_segments_ok \(probeBytes) B"
    }

    private func fileByteCount(_ url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let n = attrs[.size] as? NSNumber else { return 0 }
        return n.int64Value
    }

    private func triggerAutoStartExportIfNeeded() {
        guard autoStartExport, !didAutoStartExport else { return }
        didAutoStartExport = true
        seekMs = max(0, autoStartSeekMs)
        resumeStore.saveSeekMs(seekMs, for: item)
        // Allowed while another export runs — startExport / runExportUITask pause+archive handoff.
        guard !session.isExportActive(for: item) else { return }
        session.runExportUITask { await startExport() }
    }

    private func beginExportOnDifferentFile(_ picked: WebDAVItem, autoStart: Bool, seekMs startSeekMs: Int64 = 0) {
        let seek = max(0, startSeekMs)
        resumeStore.saveSeekMs(seek, for: picked)
        if picked.fileKey == item.fileKey {
            seekMs = seek
            guard autoStart, !session.isExportActive(for: item) else { return }
            session.runExportUITask { await startExport() }
            return
        }
        switchExportTarget = ExportSwitchTarget(item: picked, autoStart: autoStart, seekMs: seek)
    }

    private func exportRandomFile() async {
        guard !session.isExportActive(for: item) else { return }
        guard let credentials = session.credentials else {
            errorMessage = ExportError.notSignedIn.errorDescription
            return
        }
        alternateExportBusy = true
        defer { alternateExportBusy = false }
        do {
            let picked = try await AlternateExportFilePicker.pickRandom(
                excluding: item.fileKey,
                source: alternateExportSource,
                currentItem: item,
                credentials: credentials
            )
            beginExportOnDifferentFile(picked, autoStart: true, seekMs: 0)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

}
