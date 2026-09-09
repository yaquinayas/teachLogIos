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
                ContentUnavailableView("Historial no disponible", systemImage: "calendar")
                    .navigationTitle("Historial")
            }
            .tabItem { Label("Historial", systemImage: "calendar") }
            NavigationStack {
                Form {
                    LabeledContent("Encuesta inicial", value: "Completada")
                    Button("Cerrar sesión") { Task { await model.logout() } }
                        .disabled(model.isBusy)
                    if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
                }
                .navigationTitle("Perfil")
            }
            .tabItem { Label("Perfil", systemImage: "person") }
        }
    }
}
