//
//  ContentView.swift
//  teachLog
//
//  Created by Yeferson Quinayas on 9/09/26.
//

import SwiftUI

struct ContentView: View {
    @Bindable var model: AppSessionModel

    var body: some View {
        TabView {
            NavigationStack {
                if let home = model.home { HomeView(model: home) }
                else { ProgressView("Cargando Inicio") }
            }
            .tabItem { Label("Inicio", systemImage: "house") }
            NavigationStack {
                if let history = model.history { HistoryView(model: history) }
                else { ProgressView("Cargando historial") }
            }
            .tabItem { Label("Historial", systemImage: "calendar") }
            NavigationStack {
                if let profile = model.profile { ProfileView(model: profile, isBusy: model.isBusy) { await model.logout() } }
                else { ProgressView("Cargando perfil") }
            }
            .tabItem { Label("Perfil", systemImage: "person") }
        }
    }
}
