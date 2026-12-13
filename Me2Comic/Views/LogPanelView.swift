//
//  LogPanelView.swift
//  Me2Comic
//
//  日志面板：直接观察 Logger 显示实时日志、清理功能
//

import SwiftUI

// MARK: - LogPanelMinimal

struct LogPanelMinimal: View {
    var logger: ProcessingLogger
    @Environment(\.sidePanelColors) private var colors
    @State private var autoScroll = true
    @State private var hoveredIndex: Int? = nil
    @State private var selectedIndex: Int? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Title Bar
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "text.badge.checkmark")
                        .font(.system(size: 14))
                        .foregroundColor(colors.logTitleIcon)
                    
                    Text(String(localized: "ProcessingLogs"))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.textLight)
                }
                Spacer()
                
                Text(String(format: String(localized: "LogsCount"), logger.logMessages.count))
                    .font(.system(size: 11))
                    .foregroundColor(colors.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(colors.logBarBackground)
            
            // Log Content
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(logger.logMessages.indices, id: \.self) { index in
                            LogRow(
                                entry: logger.logMessages[index],
                                index: index,
                                isHovered: hoveredIndex == index,
                                onHover: { isHovering in
                                    hoveredIndex = isHovering ? index : nil
                                },
                                onCopy: {
                                    copyToClipboard(logger.logMessages[index].displayMessage)
                                }
                            )
                            .id(index)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .background(colors.background)
                .onChange(of: logger.logMessages.count) { oldCount, newCount in
                    guard autoScroll, newCount > oldCount else { return }
                    proxy.scrollTo(newCount - 1, anchor: .bottom)
                }
            }
            
            // Bottom Controls
            HStack {
                Button(action: { autoScroll.toggle() }) {
                    HStack(spacing: 6) {
                        Image(systemName: autoScroll ? "arrow.down.circle.fill" : "arrow.down.circle")
                            .font(.system(size: 12))
                        Text(String(localized: "AutoScroll"))
                            .font(.system(size: 11))
                    }
                    .foregroundColor(autoScroll ? .accentGreen : colors.secondary)
                }
                .buttonStyle(PlainButtonStyle())
                
                Spacer()
                
                Button(action: copyAllLogs) {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12))
                        Text(String(localized: "CopyAll"))
                            .font(.system(size: 11))
                    }
                    .foregroundColor(colors.logControl)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(logger.logMessages.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(colors.logBarBackground)
        }
        .background(colors.background)
    }
    
    private func copyAllLogs() {
        let logText = logger.logMessages
            .map(\.displayMessage)
            .joined(separator: "\n")
        
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logText, forType: .string)
    }
    
    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - LogRow

struct LogRow: View {
    let entry: LogEntry
    let index: Int
    let isHovered: Bool
    let onHover: (Bool) -> Void
    let onCopy: () -> Void
    @Environment(\.sidePanelColors) private var colors
    
    var body: some View {
        let foreground = rowColors
        HStack(alignment: .top, spacing: 10) {
            Text(String(format: "%03d", index + 1))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(colors.usesSoftColors ? Self.lineNumber : .textMuted)
                .frame(width: 30, alignment: .trailing)
            
            Image(systemName: iconName(for: entry.level))
                .font(.system(size: 10))
                .foregroundColor(foreground.icon)
            
            Text(entry.displayMessage)
                .font(.system(size: 12, weight: .regular))
                .foregroundColor(foreground.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .background(isHovered ? Color.bgTertiary.opacity(0.6) : Color.clear)
        .onHover(perform: onHover)
        .contextMenu {
            Button(action: onCopy) {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }
    }
    
    private func iconName(for level: LogLevel) -> String {
        switch level {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.circle.fill"
        case .debug: return "ant.fill"
        }
    }
    
    private static let lineNumber = Color(hex: "#6F747B")
    private static let info = (text: Color(hex: "#607184"), icon: Color(hex: "#808F9F"))
    private static let success = (text: Color(hex: "#3B8060"), icon: Color(hex: "#499E77"))
    private static let warning = (text: Color(hex: "#A4612E"), icon: Color(hex: "#D07934"))
    private static let error = (text: Color(hex: "#BF4B56"), icon: Color(hex: "#E2606B"))

    private var rowColors: (text: Color, icon: Color) {
        let soft = colors.usesSoftColors
        switch entry.level {
        case .info, .debug: return soft ? Self.info : (.textMuted, .textMuted)
        case .success: return soft ? Self.success : (.successGreen, .successGreen)
        case .warning: return soft ? Self.warning : (.warningOrange, .warningOrange)
        case .error: return soft ? Self.error : (.errorRed, .errorRed)
        }
    }
}
