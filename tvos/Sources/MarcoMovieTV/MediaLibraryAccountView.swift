// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import MarcoTVCore
import SwiftUI

struct MediaLibraryAccountView: View {
    @EnvironmentObject private var model: AppViewModel
    @State private var server = ""
    @State private var user = ""
    @State private var password = ""
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Emby / Jellyfin 媒体库").font(TvFont.sectionTitle)
            if let site = model.config.sites.first(where: { $0.isLocalMediaLibrary }) {
                Text(site.name)
                Button("断开媒体库") {
                    do {
                        try model.cmsClient.mediaLibrary.disconnect()
                        model.reloadLocalState()
                        message = ""
                        Task { await model.loadHomeForActiveSite() }
                    } catch { message = error.localizedDescription }
                }
            } else {
                TextField("服务器完整地址（含 http 或 https）", text: $server)
                TextField("用户名", text: $user)
                SecureField("密码", text: $password)
                Button(busy ? "正在连接…" : "登录媒体库") {
                    guard !busy else { return }
                    busy = true
                    message = ""
                    Task {
                        defer { busy = false }
                        do {
                            try await model.cmsClient.mediaLibrary.connect(server: server, username: user, password: password)
                            password = ""
                            model.reloadLocalState()
                            if let site = model.cmsClient.mediaLibrary.site { model.selectSite(site) }
                        } catch { message = error.localizedDescription }
                    }
                }
                .disabled(busy || server.isEmpty || user.isEmpty)
            }
            if !message.isEmpty { Text(message).font(TvFont.caption) }
        }
        .padding(26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TvTheme.surface.opacity(0.8))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }
}
