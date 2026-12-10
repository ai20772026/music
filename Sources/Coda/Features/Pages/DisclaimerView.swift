import SwiftUI

/// Full disclaimer text. Bump `version` whenever the terms change in substance:
/// every user is asked to accept again on next launch.
enum Disclaimer {
    static let version = 6
    static let acceptedVersionKey = "disclaimer.acceptedVersion"
    static let confirmationDelay: TimeInterval = 10

    struct Clause: Identifiable {
        let id: Int
        let title: String
        let body: String
    }

    static let summary = "请完整阅读本声明。首次进入应用需等待 10 秒，并点击“我已明确知晓并同意承担风险与后果”确认；如不同意，请点击“不同意并退出”，本应用将无法使用。"

    static let clauses: [Clause] = [
        Clause(id: 1, title: "项目性质、数据来源与使用责任",
               body: "本项目是音乐播放器客户端，不预置歌曲、歌词、封面等第三方内容数据库，也不随应用提供供用户自行导入运行的第三方音源脚本。客户端包含按用户操作访问第三方平台的功能；相关数据由对应平台或服务提供。使用者也可自行获取并导入数据、脚本或配置。使用者须自行核验数据、脚本、接口配置及内容的来源、版权和合规性，并独立承担因获取、导入、运行、使用或传播所产生的法律及版权风险。在适用法律允许的范围内，项目及维护者不对上述使用行为产生的风险承担责任或提供相关义务；本声明不排除法律规定不得排除的责任。"),
        Clause(id: 2, title: "软件性质",
               body: "合欢乐是独立开发的开源客户端，并非任何音乐平台的官方应用。除非相关权利人另有明确说明，合欢乐与音乐平台及其关联公司不存在隶属、代理、合作、授权或背书关系。平台名称、商标及服务标识均归其各自权利人所有，仅用于识别兼容的服务。"),
        Clause(id: 3, title: "内容与版权",
               body: "歌曲、音频、歌词、封面、评论及其他内容由你选择的平台或相应权利人提供。合欢乐不因展示、检索或播放这些内容而取得其所有权或授权，也不代表平台内容均可下载、复制或再传播。相关权利归各自权利人所有；请遵守平台规则及适用的版权法律。"),
        Clause(id: 4, title: "第三方音源",
               body: "应用允许你自行导入或启用第三方音源脚本。脚本及其访问的服务由第三方提供，不由合欢乐运营或控制；脚本可能按其实现与权限向外部服务发送请求或处理相关数据。导入前请审阅来源、代码及权限，并确认使用方式合法且符合相关服务条款。合欢乐不保证此类脚本或服务的安全性、准确性、可用性或合法性。"),
        Clause(id: 5, title: "账号风险",
               body: "部分功能通过非官方接口访问平台服务，可能不受平台支持，或与平台规则、用户协议不一致。平台可能变更接口、限制访问、要求重新验证或对账号采取措施。请先了解并遵守平台规则，不要利用本应用进行未经授权的批量、自动化或异常访问。账号及服务使用风险应由你结合实际情况审慎评估。"),
        Clause(id: 6, title: "数据与隐私",
               body: "为响应你的操作，应用会与所选音乐平台及功能涉及的第三方服务通信，相关服务会按其规则处理请求数据。登录凭证保存在本机钥匙串中，并会在需要时用于向对应平台发起请求；启用跨设备同步时，相关数据可能写入你选择的 iCloud Drive 目录。启用 Apple Music 动态封面时，歌曲名、艺人名和专辑名会发送至 artwork.m8tec.top；常规查询无匹配时，歌曲名和艺人名还会发送至 Apple iTunes Search API，以解析 Apple Music 专辑链接，随后该链接会发送至 artwork.m8tec.top 查询动态封面。检查更新时会访问 GitHub。导出的登录数据包含敏感凭证，请妥善保管，不要公开或交给不可信的第三方。第三方服务的数据处理受其各自政策约束。"),
        Clause(id: 7, title: "下载与缓存",
               body: "应用可能按功能在本机缓存内容，或提供由平台、音源支持的下载能力。你只能在取得必要授权且符合平台条款和适用法律的范围内使用、保存或下载内容；未经授权，不得复制、公开传播、分享或用于商业目的。下载内容的可用性、音质及持续访问由相应服务决定。"),
        Clause(id: 8, title: "用途与许可",
               body: "本软件源代码以 GNU AGPL v3.0 许可证发布。该许可证仅适用于软件本身，不授予你使用音乐平台内容、商标或第三方服务的额外权利。你应仅将本软件用于合法目的，并对自己的账号操作、内容获取、保存、使用及传播行为负责。"),
        Clause(id: 9, title: "无担保与责任限制",
               body: "在适用法律允许的范围内，本软件按“现状”提供；开发者不保证其持续可用、无错误、与所有设备或系统兼容，或满足特定用途。对于因平台接口或规则变化、第三方服务、网络或设备故障，或超出合理控制范围的原因造成的影响，开发者不作超出法律要求的保证或承担责任。本条不排除或限制适用法律规定不得排除或限制的责任，也不影响你依法享有的权利。"),
        Clause(id: 10, title: "权利通知",
               body: "如你认为本软件或项目页面侵犯了你的合法权益，请通过项目 GitHub Issues 提交具体说明、相关链接及权利证明，以便核查和处理。请勿在公开工单中提交密码、登录凭证、身份证件或其他敏感个人信息。对于第三方平台提供或托管的内容，请同时联系相应平台或权利人。"),
        Clause(id: 11, title: "条款变更",
               body: "本声明可能因功能、服务或适用规则变化而修订。重要变更可能要求你再次确认；更新后的内容自发布或应用提示的日期起适用。如不同意修订内容，请停止使用本应用，并可删除本应用及本机保存的数据。"),
    ]
}

/// Disclaimer page. With `onAgree`/`onDecline` it is the first-launch gate;
/// without them it is a read-only page with a close button.
struct DisclaimerView: View {
    var onAgree: (() -> Void)? = nil
    var onDecline: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var showsDeclineNotice = false
    @State private var confirmationSecondsRemaining = Int(Disclaimer.confirmationDelay)

    private var isGate: Bool { onAgree != nil }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "exclamationmark.shield")
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .accessibilityHidden(true)
                        Text("免责声明")
                            .font(.system(size: 28, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                        Text(Disclaimer.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Disclaimer.clauses) { clause in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(clause.id). \(clause.title)")
                                .font(.headline)
                            Text(clause.body)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            footer
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 600)
        #endif
        .interactiveDismissDisabled(isGate)
        .task {
            guard isGate else { return }
            while confirmationSecondsRemaining > 0 {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                confirmationSecondsRemaining -= 1
            }
        }
        .alert("需要同意免责声明", isPresented: $showsDeclineNotice) {
            Button("返回阅读", role: .cancel) {}
        } message: {
            Text("同意后才能使用合欢乐。如不同意，请关闭并删除本应用。")
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let onAgree {
            VStack(spacing: 10) {
                Button {
                    guard confirmationSecondsRemaining == 0 else { return }
                    onAgree()
                } label: {
                    Text(confirmationSecondsRemaining == 0
                         ? "我已明确知晓并同意承担风险与后果"
                         : "请阅读声明（\(confirmationSecondsRemaining) 秒后可确认）")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(confirmationSecondsRemaining > 0)
                .accessibilityIdentifier("disclaimerAgree")
                Button("不同意并退出") {
                    if let onDecline { onDecline() } else { showsDeclineNotice = true }
                }
                .buttonStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("disclaimerDecline")
            }
        } else {
            Button {
                dismiss()
            } label: {
                Text("关闭")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(.bordered)
        }
    }
}
