#if VARCONT_DIRECT_LICENSING
import AppKit
import SwiftUI

struct LicenseActivationSheetView: View {
    let onDismiss: () -> Void
    @State private var manager = DirectLicenseManager.shared
    @State private var licenseKeyInput: String = ""

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Image(systemName: manager.isLicensed ? "checkmark.seal.fill" : "key.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(manager.isLicensed ? Color.green : Color.accentColor)

                Text(manager.isLicensed ? "VarCont License Active" : "Unlock VarCont")
                    .font(.title.bold())

                Text(subtitleText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 28)
            .padding(.bottom, 20)
            .padding(.horizontal, 32)

            Divider().padding(.horizontal, 28)

            VStack(alignment: .leading, spacing: 11) {
                featureRow("waveform.path.ecg", "Unlimited Continuation Runs", "Full Depth 1→2→3 bifurcation trees, folds, and Maxwell points")
                featureRow("function", "Custom Potentials & Substrates", "Forward AutoDiff formulas with Winkler elastic foundation")
                featureRow("square.and.arrow.up", "Publication Exports", "Vector PDF, 3× PNG, CSV, JSON receipts, and LaTeX tables")
                featureRow("lock.shield", "100% Offline After Activation", "Ed25519-signed license stored in macOS Keychain · up to 2 Macs")
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 20)

            Divider().padding(.horizontal, 28)

            actionSection
                .padding(.horizontal, 32)
                .padding(.top, 18)
                .padding(.bottom, 24)
        }
        .frame(width: 440)
        .onAppear {
            manager.clearError()
            manager.refreshFromKeychain()
        }
    }

    private var subtitleText: String {
        if manager.isLicensed {
            return "Unlimited variational continuation is unlocked on this Mac."
        }
        if manager.remainingFreeRuns > 0 {
            return "You have \(manager.remainingFreeRuns) of \(DirectLicenseManager.totalFreeRuns) free continuation runs remaining.\nActivate a 2-Mac direct license anytime for unlimited runs."
        }
        return "You’ve used all \(DirectLicenseManager.totalFreeRuns) free continuation runs.\nActivate a license key or purchase a one-time 2-Mac license to continue."
    }

    @ViewBuilder
    private var actionSection: some View {
        VStack(spacing: 12) {
            if manager.isLicensed, let payload = manager.licensePayload {
                VStack(alignment: .leading, spacing: 4) {
                    if !payload.email.isEmpty {
                        Text("Licensed to \(payload.email)")
                            .font(.subheadline.bold())
                    } else {
                        Text("Direct License Active")
                            .font(.subheadline.bold())
                    }
                    Text("\(payload.seatsUsed) of \(payload.maxSeats) Macs used · \(payload.licenseKey)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                if let error = manager.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 10) {
                    Button {
                        Task { await manager.deactivate() }
                    } label: {
                        HStack(spacing: 6) {
                            if manager.isBusy {
                                ProgressView().controlSize(.small)
                            }
                            Text("Deactivate This Mac")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .disabled(manager.isBusy)

                    Button {
                        onDismiss()
                    } label: {
                        Text("Done")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            } else {
                HStack(spacing: 8) {
                    TextField("Enter license key (VCNT-…)", text: $licenseKeyInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit {
                            guard !manager.isBusy,
                                  !licenseKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                            Task {
                                await manager.activate(key: licenseKeyInput)
                                if manager.isLicensed {
                                    onDismiss()
                                }
                            }
                        }

                    Button {
                        Task {
                            await manager.activate(key: licenseKeyInput)
                            if manager.isLicensed {
                                onDismiss()
                            }
                        }
                    } label: {
                        if manager.isBusy {
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 72)
                        } else {
                            Text("Activate")
                                .fontWeight(.semibold)
                                .frame(width: 72)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(manager.isBusy || licenseKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Button {
                    NSWorkspace.shared.open(LicenseAPIClient.checkoutURL)
                } label: {
                    Text("Buy Direct — $9.99 (2 Macs)")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Text("One-time purchase · 2 Macs · No subscription")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let error = manager.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 14) {
                    Button("Re-download VarCont (.dmg)") {
                        NSWorkspace.shared.open(LicenseAPIClient.redownloadURL)
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)

                    Text("·").font(.caption).foregroundStyle(.secondary)

                    Link("Privacy Policy",
                         destination: URL(string: "https://siliconsuite.app/VarCont/privacy.html")!)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button("Not Now") {
                    onDismiss()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func featureRow(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.bold())
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
#endif
