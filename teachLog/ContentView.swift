//
//  ContentView.swift
//  teachLog
//
//  Created by Yeferson Quinayas on 9/09/26.
//

import SwiftUI

struct ContentView: View {
    @Bindable var model: AppSessionModel
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                if let home = model.home { HomeView(model: home) }
                else { ProgressView("Cargando Inicio") }
            }
            .tabItem { Label("Inicio", systemImage: "house") }
            .tag(0)
            NavigationStack {
                if let history = model.history { HistoryView(model: history) }
                else { ProgressView("Cargando historial") }
            }
            .tabItem { Label("Historial", systemImage: "calendar") }
            .tag(1)
            NavigationStack {
                if let profile = model.profile { ProfileView(model: profile, isBusy: model.isBusy) { await model.logout() } }
                else { ProgressView("Cargando perfil") }
            }
            .tabItem { Label("Perfil", systemImage: "person") }
            .tag(2)
        }
        .task { openRetrospectiveIfRequested() }
        .onReceive(NotificationCenter.default.publisher(for: .openRetrospectiveFromDailyReminder)) { _ in
            openRetrospectiveIfRequested()
        }
    }

    private func openRetrospectiveIfRequested() {
        guard UserDefaults.standard.bool(forKey: TeachLogNotificationDelegate.pendingDestinationKey),
              let home = model.home else { return }
        UserDefaults.standard.removeObject(forKey: TeachLogNotificationDelegate.pendingDestinationKey)
        selectedTab = 0
        home.registerPastFromReminder()
    }
}
