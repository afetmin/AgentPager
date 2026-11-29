import SwiftUI
import UIKit

struct PairingScreen: View {
    let pairingError: String?
    let onPair: (String) -> Void

    @State private var manualText = ""
    @FocusState private var editorFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let compactWidth = proxy.size.width < 720
            HStack(spacing: compactWidth ? 24 : 44) {
                QRCodeScannerView(onResult: onPair)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(
                        Rectangle()
                            .stroke(AgentGridColors.divider, lineWidth: 1)
                    )

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("AGENTPAGER")
                            .font(.pixel(compactWidth ? 26 : 30, weight: .bold))
                            .foregroundStyle(AgentGridColors.text)
                            .tracking(2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        Spacer().frame(height: 10)

                        Text("扫描电脑上的二维码")
                            .font(.pixel(16))
                            .foregroundStyle(AgentGridColors.cyan)

                        Spacer().frame(height: 8)

                        Text("在电脑上打开 AgentPager Bridge → 连接，\n扫描其中显示的二维码")
                            .font(.pixel(12))
                            .foregroundStyle(AgentGridColors.muted)
                            .lineSpacing(6)

                        Spacer().frame(height: 18)

                        Text("无法扫码？粘贴电脑端配对文本")
                            .font(.pixel(10))
                            .foregroundStyle(AgentGridColors.muted)
                            .padding(.bottom, 6)

                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $manualText)
                                .font(.pixel(11))
                                .foregroundStyle(AgentGridColors.text)
                                .scrollContentBackground(.hidden)
                                .focused($editorFocused)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .padding(8)
                                .frame(height: compactWidth ? 74 : 88)
                                .background(AgentGridColors.surface)
                                .overlay(
                                    Rectangle()
                                        .stroke(
                                            editorFocused ? AgentGridColors.cyan : AgentGridColors.divider,
                                            lineWidth: 1
                                        )
                                )
                                .accessibilityIdentifier("pairing-manual-input")

                            if manualText.isEmpty {
                                Text("{\"version\":1,\"serviceID\":\"...\",\"host\":\"...\",\"port\":49362,\"secret\":\"...\"}")
                                    .font(.pixel(10))
                                    .foregroundStyle(AgentGridColors.dimmed)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 16)
                                    .allowsHitTesting(false)
                            }
                        }

                        Spacer().frame(height: 12)

                        HStack(spacing: 10) {
                            Button {
                                editorFocused = false
                                onPair(manualText)
                            } label: {
                                Text("连接 Bridge")
                                    .font(.pixel(12, weight: .bold))
                                    .foregroundStyle(
                                        canSubmit ? AgentGridColors.background : AgentGridColors.dimmed
                                    )
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(
                                        canSubmit ? AgentGridColors.amber : AgentGridColors.surfaceRaised
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSubmit)
                            .accessibilityIdentifier("pairing-connect-button")

                            PixelButton("粘贴剪贴板", color: AgentGridColors.muted) {
                                if let pasted = UIPasteboard.general.string {
                                    manualText = pasted
                                }
                            }
                            .accessibilityIdentifier("pairing-paste-button")
                        }

                        if let pairingError {
                            Text(pairingError)
                                .font(.pixel(12))
                                .foregroundStyle(AgentGridColors.red)
                                .padding(.top, 10)
                                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                                .accessibilityIdentifier("pairing-error-text")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height - 56, alignment: .leading)
                }
                .frame(width: (proxy.size.width - (compactWidth ? 80 : 100)) * 0.48)
            }
            .padding(.horizontal, compactWidth ? 20 : 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AgentGridColors.background)
            .animation(.easeOut(duration: 0.18), value: pairingError)
        }
        .background(AgentGridColors.background.ignoresSafeArea())
        .onTapGesture {
            editorFocused = false
        }
    }

    private var canSubmit: Bool {
        !manualText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
