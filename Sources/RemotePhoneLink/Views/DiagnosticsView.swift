import SwiftUI

struct DiagnosticsView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(YQColor.primary)
                    .frame(width: 38, height: 38)
                    .background(
                        YQColor.primary.opacity(0.1),
                        in: RoundedRectangle(cornerRadius: YQRadius.control, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("诊断与日志")
                        .font(YQFont.h3)
                        .foregroundStyle(YQColor.textPrimary)
                    Text("连接、恢复和兼容降级记录；设备标识与地址会被隐藏。")
                        .font(YQFont.caption)
                        .foregroundStyle(YQColor.textSecondary)
                }
                Spacer()
            }
            .padding(.horizontal, YQSpacing.xl)
            .frame(height: 68)
            .background(YQColor.canvas)

            Divider().overlay(YQColor.border)

            if model.diagnostics.isEmpty {
                ContentUnavailableView(
                    "暂无诊断记录",
                    systemImage: "waveform.path.ecg",
                    description: Text("连接、重试和兼容降级信息会显示在这里。")
                )
            } else {
                List(model.diagnostics) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: icon(for: entry.level))
                            .foregroundStyle(color(for: entry.level))
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.message)
                                .font(YQFont.body)
                                .foregroundStyle(YQColor.textPrimary)
                                .textSelection(.enabled)
                            Text(entry.date.formatted(date: .omitted, time: .standard))
                                .font(YQFont.micro.monospacedDigit())
                                .foregroundStyle(YQColor.textSecondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .listRowBackground(YQColor.canvas)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(YQColor.canvas)
        .navigationTitle("")
        .toolbar {
            ToolbarItemGroup {
                Button("导出诊断报告") { model.exportDiagnostics() }
                Button("复制日志") { model.copyDiagnostics() }
                    .disabled(model.diagnostics.isEmpty)
                Button("清空", role: .destructive) { model.clearDiagnostics() }
                    .disabled(model.diagnostics.isEmpty)
            }
        }
    }

    private func icon(for level: DiagnosticLevel) -> String {
        switch level {
        case .info: "info.circle"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    private func color(for level: DiagnosticLevel) -> Color {
        switch level {
        case .info: YQColor.textSecondary
        case .success: YQColor.success
        case .warning: YQColor.warning
        case .error: YQColor.error
        }
    }
}
