import SwiftUI

/// Form for creating or editing a `RigProfile`. Used in two presentation contexts:
/// - Embedded in the right pane of `RigProfilesWindow` (no modal dismiss; Save persists in place)
/// - As a sheet via `RigProfileEditorSheet` for inline "Configure rig" prompts
///
/// The view itself owns no save logic — it operates on a `Binding<RigProfile>` and reports
/// changes via `onSave` / `onDiscard` callbacks. Callers decide what those mean.
struct RigProfileEditorView: View {
    @Binding var profile: RigProfile
    var phd2ProfileName: String?
    /// Optional guide-train values harvested from an open log's header. When present,
    /// a "Suggest from open log" button appears in the Guide-train section.
    var guideTrainHint: GuideTrainHint?
    var onSave: (() -> Void)?
    var onDiscard: (() -> Void)?

    struct GuideTrainHint: Equatable, Sendable {
        let focalLengthMm: Double      // post-reducer effective FL reported by PHD2
        let pixelSizeMicrons: Double
        let binning: Int
        let cameraName: String?        // for the button label
    }

    var body: some View {
        Form {
            Section {
                LabeledContent(RigIdentity.isASIAirKey(profile.currentName) ? "ASIAir guide train" : "PHD2 profile") {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Text(profile.currentName.isEmpty ? "(none)" : profile.currentName)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                    }
                }
                TextField("Display name (optional)",
                          text: Binding(
                            get: { profile.displayName ?? "" },
                            set: { profile.displayName = $0.isEmpty ? nil : $0 }
                          ),
                          prompt: Text(profile.currentName.isEmpty ? "Edge 11 + ASI2600MM" : profile.currentName))
                    .textFieldStyle(.roundedBorder)
                if !profile.nameHistory.isEmpty {
                    LabeledContent("Past PHD2 names") {
                        Text(profile.nameHistory.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Identity")
            } footer: {
                if RigIdentity.isASIAirKey(profile.currentName) {
                    Text("ASIAir logs don't name a PHD2 profile, so this rig matches logs by guide camera, guide focal length, and mount, as written in each log's header. It isn't editable here. The display name is just for your UI (sidebar entries, chart titles); leave it blank to show the guide train.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("The PHD2 profile name is the foreign key that matches logs to this rig. It's set when a log is first ingested and isn't editable here. The display name is just for your UI (sidebar entries, chart titles); leave it blank to fall back to the PHD2 name.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Mount") {
                Picker("Class", selection: $profile.mountClass) {
                    ForEach(MountClass.allCases, id: \.self) { c in
                        Text(c.displayName).tag(c)
                    }
                }
                Toggle("Has high-precision encoders", isOn: $profile.hasHighPrecisionEncoders)
                    .help("PHD2's New Profile Wizard exposes this checkbox. When on, the recommender biases toward encoder-mount advice (LowPass2, Variable Exposure Delays).")
                TextField("Mount model", text: Binding(
                    get: { profile.mountModel ?? "" },
                    set: { profile.mountModel = $0.isEmpty ? nil : $0 }
                ), prompt: Text("10Micron GM1000HPS"))
                .textFieldStyle(.roundedBorder)
            }

            Section {
                doubleField("OTA focal length", value: $profile.imagingFocalLength, unit: "mm")
                doubleField("Imaging camera pixel size",
                            value: $profile.imagingPixelSize, unit: "μm")
                Picker("Binning", selection: $profile.imagingBinning) {
                    ForEach(1...4, id: \.self) { Text("\($0)×\($0)").tag($0) }
                }
                optionalDoubleField("Reducer factor", value: $profile.reducerFactor, unit: "×")
                    .help("Leave blank if you image at the native focal length. A 0.7× reducer is 0.7.")
                if profile.isImagingScaleConfigured {
                    LabeledContent("Computed imaging scale") {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "%.3f\"/px", profile.imagingPixelScale))
                                .monospacedDigit()
                                .font(.callout)
                            if let reducer = profile.reducerFactor, reducer != 1.0 {
                                Text("(effective FL: \(Int((profile.imagingFocalLength * reducer).rounded()))mm)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Imaging train")
            } footer: {
                Text("Enter the OTA's nominal focal length and your **imaging** camera's pixel size. PHD2's log header doesn't know these: only the guide-train values appear there. Enter a reducer factor only if you image with a reducer, and leave it blank otherwise.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Configuration", selection: $profile.guideConfiguration) {
                    ForEach(GuideConfiguration.allCases, id: \.self) { c in
                        Text(c.rawValue).tag(c)
                    }
                }
                if profile.guideConfiguration != .sameOptics {
                    doubleField("Guide focal length", value: $profile.guideFocalLength, unit: "mm")
                    doubleField("Guide camera pixel size",
                                value: $profile.guideCameraPixelSize, unit: "μm")
                    Picker("Guide binning", selection: $profile.guideBinning) {
                        ForEach(1...4, id: \.self) { Text("\($0)×\($0)").tag($0) }
                    }
                    if profile.guidePixelScale > 0 {
                        LabeledContent("Computed guide scale") {
                            Text(String(format: "%.3f\"/px", profile.guidePixelScale))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let hint = guideTrainHint {
                        Button {
                            applyHint(hint)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "wand.and.stars")
                                Text("Fill from open log\(hint.cameraName.map { " (\($0))" } ?? "")")
                            }
                            .font(.caption)
                        }
                    }
                }
            } header: {
                Text("Guide train")
            } footer: {
                Text("These values are visible in the PHD2 log header — focal length is the post-reducer effective length when guiding through the same OTA as imaging (OAG), or the guide-scope's FL otherwise.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Notes") {
                TextEditor(text: Binding(
                    get: { profile.notes ?? "" },
                    set: { profile.notes = $0.isEmpty ? nil : $0 }
                ))
                .frame(minHeight: 60)
            }

            if onSave != nil || onDiscard != nil {
                Section {
                    HStack {
                        if onDiscard != nil {
                            Button("Discard changes", role: .destructive) { onDiscard?() }
                        }
                        Spacer()
                        if let save = onSave {
                            Button("Save changes") { save() }
                                .buttonStyle(.borderedProminent)
                                .disabled(profile.currentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func applyHint(_ hint: GuideTrainHint) {
        profile.guideFocalLength = hint.focalLengthMm
        profile.guideCameraPixelSize = hint.pixelSizeMicrons
        profile.guideBinning = hint.binning
    }

    @ViewBuilder
    /// A number field with its unit beside it. The field's own title is hidden:
    /// in a grouped form a text field draws its title as a visible label, which
    /// would repeat the row's label next to the value.
    private func doubleField(_ title: String, value: Binding<Double>, unit: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: value, format: .number.precision(.fractionLength(0...3)))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 110)
                    .multilineTextAlignment(.trailing)
                unitLabel(unit)
            }
        }
    }

    /// Fixed width so the fields line up whatever the unit is.
    private func unitLabel(_ unit: String) -> some View {
        Text(unit)
            .foregroundStyle(.secondary)
            .font(.caption)
            .frame(width: 24, alignment: .leading)
    }

    @ViewBuilder
    private func optionalDoubleField(_ title: String, value: Binding<Double?>, unit: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: value, format: .number.precision(.fractionLength(0...3)),
                          prompt: Text("None"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 110)
                    .multilineTextAlignment(.trailing)
                unitLabel(unit)
            }
        }
    }
}

/// Modal-presentation wrapper used by inline prompts. Wraps the editor in a NavigationStack
/// with proper Cancel/Save toolbar items that dismiss when tapped.
struct RigProfileEditorSheet: View {
    @State var profile: RigProfile
    var phd2ProfileName: String?
    var onSave: (RigProfile) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RigProfileEditorView(profile: $profile, phd2ProfileName: phd2ProfileName)
                .navigationTitle(profile.currentName.isEmpty ? "New rig profile" : profile.currentName)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if profile.currentName.isEmpty, let name = phd2ProfileName {
                                profile.currentName = name
                            }
                            onSave(profile)
                            dismiss()
                        }
                        .disabled(profile.currentName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
        }
        .frame(minWidth: 540, minHeight: 640)
    }
}

#Preview("Embedded") {
    @Previewable @State var profile = RigProfile(currentName: "Edge-10m")
    RigProfileEditorView(profile: $profile, phd2ProfileName: "Edge-10m",
                         onSave: {}, onDiscard: {})
        .frame(width: 560, height: 720)
}
