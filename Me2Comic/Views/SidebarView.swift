//
//  SidebarView.swift
//  Me2Comic
//
//  侧边栏：应用信息、状态指示、导航菜单、直接观察 Logger 组件
//

import AppKit
import SwiftUI

// MARK: - Sidebar View

/// Navigation sidebar containing app branding, system status, and controls
struct SidebarView: View {
    let engineStatus: EngineStatus
    let onRetryDetection: () -> Void
    @Binding var selectedTab: String
    @Binding var showLogs: Bool
    var logger: ProcessingLogger
    
    private let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    private let buildVersion = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? String(localized: "BuildVersionDefault")
    
    var body: some View {
        ZStack {
            VisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                .ignoresSafeArea()
            
            Color.bgSecondary
                .opacity(0.99)
                .ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Logo Area
                VStack(spacing: 16) {
                    Image(nsImage: NSImage(named: NSImage.Name("AppIcon")) ?? NSImage())
                        .resizable()
                        .scaledToFit()
                        .frame(width: 80, height: 80)

                    VStack(spacing: 4) {
                        Text("Me2Comic")
                            .font(.system(size: 22, weight: .light, design: .rounded))
                            .foregroundColor(.textLight)
                        
                        Text("Version \(appVersion) (Build \(buildVersion))")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundColor(.textMuted)
                            .tracking(1)
                    }
                }
                .padding(.vertical, 30)
                
                Group {
                    if case .failed(let error) = engineStatus {
                        EngineErrorView(error: error, onRetry: onRetryDetection)
                    } else {
                        EngineStatusCard(isReady: engineStatus.engine != nil)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
                
                Divider()
                    .background(Color.textMuted.opacity(0.2))
                
                // Tab Navigation
                VStack(spacing: 4) {
                    NavigationItem(
                        icon: "square.grid.2x2",
                        title: String(localized: "BasicSettings"),
                        isSelected: selectedTab == "basic",
                        action: { selectedTab = "basic" }
                    )
                    
                    NavigationItem(
                        icon: "slider.horizontal.3",
                        title: String(localized: "AdvancedParameters"),
                        isSelected: selectedTab == "advanced",
                        action: { selectedTab = "advanced" }
                    )
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 12)
                
                Spacer()
                
                // CPU Usage Monitor
                CPUUsageChartView()
                
                Divider()
                    .background(Color.textMuted.opacity(0.2))
                
                // Bottom Controls
                VStack(spacing: 12) {
                    HStack {
                        Image(systemName: showLogs ? "doc.text" : "doc.text.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.textMuted)
                        
                        Text(String(localized: "ShowLogs"))
                            .font(.system(size: 13, weight: .regular))
                            .foregroundColor(.textMuted)
                        
                        Spacer()
                        
                        Toggle(isOn: $showLogs) {
                            EmptyView()
                        }
                        .labelsHidden()
                        .toggleStyle(MinimalToggleStyle())
                    }
                    .padding(.horizontal, 20)
                    
                    if !logger.logMessages.isEmpty {
                        Button(action: {
                            logger.logMessages.removeAll()
                        }) {
                            HStack {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                Text(String(format: String(localized: "ClearLogsCount"), logger.logMessages.count))
                                    .font(.system(size: 12, weight: .regular))
                            }
                            .foregroundColor(.textMuted)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .background(Color.bgTertiary.opacity(0.3))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.horizontal, 20)
                        .transition(.opacity)
                    }
                }
                .padding(.vertical, 20)
            }
        }
    }
}

private struct EngineStatusCard: View {
    let isReady: Bool

    var body: some View {
        let tint = isReady ? Color.successGreen : Color.warningOrange
        HStack(spacing: 10) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
                .background {
                    Circle().fill(tint.opacity(0.2)).frame(width: 18, height: 18)
                }
                .overlay {
                    if isReady { ReadyPulse() }
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "GraphicsMagick")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.textLight)
                Text(isReady ? String(localized: "Ready") : String(localized: "Detecting"))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textMuted)
            }
            Spacer()
        }
        .padding(.leading, 6)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.bgTertiary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.3)))
        .accessibilityElement(children: .combine)
    }
}

private struct ReadyPulse: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        Circle()
            .stroke(Color.successGreen, lineWidth: 8)
            .scaleEffect(expanded && !reduceMotion ? 2 : 1)
            .opacity(expanded ? 0 : 0.5)
            .onAppear {
                let animation: Animation = reduceMotion
                    ? .timingCurve(0.23, 1, 0.32, 1, duration: 0.25)
                    : .linear(duration: 0.5).repeatCount(3, autoreverses: false)
                withAnimation(animation) {
                    expanded = true
                }
            }
    }
}

private struct EngineErrorView: View {
    let error: ProcessingError
    let onRetry: () -> Void
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("EngineUnavailable", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.errorRed)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("ErrorDetails") { showDetails = true }
                    .popover(isPresented: $showDetails) {
                        Text(error.localizedDescription)
                            .textSelection(.enabled)
                            .frame(maxWidth: 320, alignment: .leading)
                            .padding()
                    }
                Spacer()
                Button("RetryDetection", action: onRetry)
            }
            .font(.system(size: 11))
        }
        .padding(12)
        .background(Color.bgTertiary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.errorRed.opacity(0.3)))
    }
}

// MARK: - Navigation Item

struct NavigationItem: View {
    let icon: String
    let title: String
    let isSelected: Bool
    let action: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: isSelected ? .medium : .regular))
                    .foregroundColor(isSelected ? .accentGreen : .textMuted)
                    .frame(width: 24)
                
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .medium : .regular))
                    .foregroundColor(isSelected ? .textLight : .textMuted)
                
                Spacer()
                
                if isSelected {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.accentGreen)
                        .frame(width: 3, height: 16)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentGreen.opacity(0.15) : (isHovered ? Color.bgTertiary.opacity(0.2) : Color.clear))
                    .animation(.easeInOut(duration: 0.1), value: isHovered)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
