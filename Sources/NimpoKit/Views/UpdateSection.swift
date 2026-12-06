import SwiftUI
import NimpoCore

/// 设置里的「更新」：当前版本、自动检查更新、检查更新、有新版本时的更新按钮。
struct UpdateSection: View {
    let model: AppModel

    var body: some View {
        let u = model.updater
        SettingsGroup(title: "更新", sub: u.canCheck ? u.channelHint : nil) {
            HStack(spacing: 8) {
                Text("当前版本").foregroundStyle(Theme.ink2)
                Spacer()
                Text(u.versionLabel)
                // App Store / TestFlight 版不显示安装方式（审核时装的也是这一种）
                if u.channel != .store {
                    Text(u.channel.name)
                        .font(.system(size: 11)).foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.line))
                }
            }
            if u.canCheck {
                Toggle(isOn: Binding(get: { u.autoCheck }, set: { u.autoCheck = $0 })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("自动检查更新")
                        Text("打开 Nimpo 时检查，有新版本会提醒").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                    }
                }
                Divider()
                if let p = u.installProblem {
                    Text(p).font(.system(size: 12)).foregroundStyle(Theme.vermilion).fixedSize(horizontal: false, vertical: true)
                }
                if let f = u.newer { newVersion(f, u) }
                status(u)
            } else if u.channel != .store {
                Text(u.channel == .dev ? "开发版不检查更新。" : "这个版本没有设置检查更新的地址。")
                    .font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
        }
        .font(.system(size: 14))
    }

    func newVersion(_ f: UpdateFeed, _ u: Updater) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Theme.vermilion).frame(width: 8, height: 8)
                Text("有新版本：\(UpdatePolicy.label(version: f.version, build: f.build))").font(.system(size: 14, weight: .semibold))
                if let d = f.published {
                    Text(d.formatted(.dateTime.month().day())).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
            }
            if let n = f.notes {
                Text(n).font(.system(size: 12)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            }
            Button(u.actionTitle(f)) { u.install(f) }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 220)
                .disabled(u.isBusy)
        }
    }

    @ViewBuilder func status(_ u: Updater) -> some View {
        switch u.state {
        case .downloading(let p):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: p).tint(Theme.vermilion)
                Text("正在下载新版本… \(Int(p * 100))%").font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
        case .installing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在安装，Nimpo 会自动退出并重新打开…").font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
        default:
            HStack(alignment: .center, spacing: 10) {
                Text(statusLine(u))
                    .font(.system(size: 12))
                    .foregroundStyle(isFailed(u) ? Theme.vermilion : Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    Task { await u.check(manual: true) }
                } label: {
                    if u.state == .checking { ProgressView().controlSize(.small) } else { Text("检查更新") }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(u.isBusy)
            }
        }
    }

    func isFailed(_ u: Updater) -> Bool {
        if case .failed = u.state { return true }
        return false
    }

    func statusLine(_ u: Updater) -> String {
        let checked = u.lastCheck.map { "\($0.formatted(date: .omitted, time: .shortened)) 检查" }
        switch u.state {
        case .checking: return "正在检查…"
        case .failed(let m): return m
        case .upToDate: return "已是最新版本" + (checked.map { "（\($0)）" } ?? "")
        case .available: return checked ?? ""
        default: return checked ?? "还没检查过"
        }
    }
}

/// 自动检查发现新版本时弹的提醒里的字。
enum UpdatePromptText {
    @MainActor static func message(_ f: UpdateFeed, updater u: Updater) -> String {
        var lines: [String] = []
        var head = UpdatePolicy.label(version: f.version, build: f.build)
        if let d = f.published { head += " · \(d.formatted(.dateTime.month().day())) 发布" }
        lines.append(head)
        if let n = f.notes { lines.append(n) }
        if let p = u.installProblem { lines.append(p) }
        switch u.channel {
        case .dmg: lines.append("点「\(u.actionTitle(f))」后自动下载，Nimpo 退出并换成新版本后会重新打开。")
        case .adhoc: lines.append(f.manifest != nil ? "点「安装新版本」后，在系统弹窗里点「安装」。" : "在下载网页上重新安装。")
        case .sideload, .dev, .store: lines.append("到下载网页下载新的 .ipa，用签名工具重新安装。")
        }
        return lines.joined(separator: "\n")
    }
}
