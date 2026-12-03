// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import MarcoTVCore
import SwiftUI

struct AndroidGatewaySettings: View {
    @EnvironmentObject private var appModel: AppViewModel
    @State private var address = ""
    @State private var token = ""
    @State private var deviceName = ""
    @State private var message = ""
    @State private var pairing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Android 蜘蛛网关")
                .font(TvFont.sectionTitle)
            Text("在同一局域网的 Android 手机或盒子上打开 Marco Movie 的「局域网蜘蛛网关」，输入设备显示的地址和令牌。播放期间请保持网关开启。")
                .font(TvFont.caption)
                .foregroundColor(TvTheme.secondaryText)
            TvGlassInputField(title: "网关地址", placeholder: "输入设备显示的完整地址和端口", text: $address, systemImage: "network")
            TvGlassInputField(title: "设备令牌", placeholder: "Android 网关显示的访问令牌", text: $token, systemImage: "key", isSecure: true)
            HStack(spacing: 16) {
                Button(pairing ? "正在验证…" : "验证并配对") {
                    guard !pairing else { return }
                    pairing = true
                    Task { @MainActor in
                        defer { pairing = false }
                        do {
                            let result = try await appModel.cmsClient.spiderGateway.pair(address: address, token: token)
                            token = ""
                            deviceName = result.deviceName
                            message = ""
                            appModel.reloadLocalState()
                        } catch {
                            message = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(TvPillButtonStyle(prominent: true))
                .disabled(pairing || address.isEmpty || token.isEmpty)
                if !deviceName.isEmpty {
                    Button("解除配对") {
                        do {
                            try appModel.cmsClient.spiderGateway.disconnect()
                            deviceName = ""
                            address = ""
                            token = ""
                            message = "已解除配对"
                            appModel.reloadLocalState()
                        } catch {
                            message = error.localizedDescription
                        }
                    }
                    .buttonStyle(TvPillButtonStyle())
                    .disabled(pairing)
                    Text("已配对 · \(deviceName)").font(TvFont.caption)
                }
            }
            if !message.isEmpty {
                Text(message).font(TvFont.caption).foregroundColor(TvTheme.secondaryText)
            }
        }
        .onAppear {
            if let paired = appModel.cmsClient.spiderGateway.pairing {
                address = paired.endpoint.absoluteString
                deviceName = paired.deviceName
            }
        }
    }
}
