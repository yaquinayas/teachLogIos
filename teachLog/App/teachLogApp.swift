//
//  teachLogApp.swift
//  teachLog
//
//  Created by Yeferson Quinayas on 9/09/26.
//

import SwiftUI

@main
struct teachLogApp: App {
    @UIApplicationDelegateAdaptor(TeachLogNotificationDelegate.self) private var notificationDelegate
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var model: AppSessionModel?
    private let syncCoordinator: OpportunisticSyncCoordinator?
    private let connectivityMonitor: ConnectivityMonitor?
    private let backgroundSync: BackgroundSyncController?
    private let healthBackground: HealthBackgroundDelivery?
    private let dailyReminder: DailyActivityReminderController?

    init() {
        do {
            let configuration = try APIConfiguration()
            var storeURL: URL?
            var credentialStore: any CredentialStore = KeychainCredentialStore(service: Bundle.main.bundleIdentifier ?? "com.unicauca.teachLog")
            var transport: any HTTPTransport = HTTPClient()
            #if DEBUG
            if let environment = try LiveSessionUITestEnvironment.current() {
                storeURL = environment.storeURL
                credentialStore = environment.credentials
                transport = environment.transport
            }
            #endif
            let container = try TeachLogPersistence.makeContainer(url: storeURL)
            let authentication = DefaultAuthenticationRepository(
                store: credentialStore, transport: transport, authBaseURL: configuration.authBaseURL)
            let onboarding = DefaultOnboardingRepository(authentication: authentication, configuration: configuration,
                submissions: SwiftDataOnboardingSubmissionStore(modelContainer: container))
            let cache = SwiftDataCatalogCache(modelContainer: container)
            let tracking = SwiftDataTrackingRepository(modelContainer: container)
            let dailyReminder = DailyActivityReminderController(tracking: tracking)
            self.dailyReminder = dailyReminder
            dailyReminder.register()
            let healthRepository = SwiftDataHealthRepository(modelContainer: container)
            let healthReader = HealthKitClient()
            let healthSync = HealthSyncService(repository: healthRepository, authentication: authentication,
                                               baseURL: configuration.wearableBaseURL)
            let healthBackground = HealthBackgroundDelivery(authentication: authentication, reader: healthReader,
                                                            repository: healthRepository, sync: healthSync)
            self.healthBackground = healthBackground
            let catalog = DefaultActivityCatalogRepository(authentication: authentication, baseURL: configuration.trackingBaseURL, cache: cache)
            let contexts = DefaultTeachingContextsRepository(authentication: authentication, baseURL: configuration.trackingBaseURL, cache: cache)
            let sync = TrackingSyncService(repository: tracking, authentication: authentication, baseURL: configuration.trackingBaseURL)
            let syncCoordinator = OpportunisticSyncCoordinator {
                try? await sync.synchronize()
                try? await healthBackground.synchronizeIfConfigured()
            }
            self.syncCoordinator = syncCoordinator
            let connectivityMonitor = ConnectivityMonitor(coordinator: syncCoordinator)
            self.connectivityMonitor = connectivityMonitor
            connectivityMonitor.start()
            let backgroundSync = BackgroundSyncController {
                try await sync.synchronize()
                try await healthBackground.synchronizeIfConfigured()
            }
            self.backgroundSync = backgroundSync
            backgroundSync.register()
            _model = State(initialValue: AppSessionModel(authentication: authentication, onboarding: onboarding, onSessionEnded: {
                dailyReminder.deactivate()
            }, makeHome: {
                let teacherID = try await authentication.teacherID()
                let remote = DefaultRemoteSessionRepository(authentication: authentication, baseURL: configuration.trackingBaseURL, teacherID: teacherID)
                let suggestions = DefaultActivitySuggestionRepository(authentication: authentication, baseURL: configuration.trackingBaseURL, teacherID: teacherID)
                let makeSuggestions = { contextID, categories in
                    ActivitySuggestionsViewModel(contextID: contextID, categories: categories, repository: suggestions)
                }
                #if DEBUG
                try await LiveSessionUITestEnvironment.seedSessionIfNeeded(repository: tracking, teacherID: teacherID)
                #endif
                let live = DefaultLiveSessionService(teacherID: teacherID, authentication: authentication, tracking: tracking, cache: cache, remote: remote, sync: sync)
                let recoveryEditorService = DefaultSessionTimeEditorService(teacherID: teacherID, authentication: authentication,
                    tracking: tracking, drafts: tracking, validator: DefaultSessionEditActivityValidator(cache: cache), sync: sync,
                    conflicts: DefaultSessionConflictService(teacherID: teacherID, authentication: authentication, tracking: tracking, remote: remote))
                let retrospective = DefaultRetrospectiveService(teacherID: teacherID, authentication: authentication, repository: tracking,
                    cache: cache, conflicts: DefaultSessionConflictService(teacherID: teacherID, authentication: authentication, tracking: tracking, remote: remote), sync: sync)
                return HomeViewModel(service: live, contexts: contexts, catalog: catalog, cache: cache, teacherID: teacherID, makeRetrospective: { available in
                    RetrospectiveViewModel(contexts: available, service: retrospective, factory: { contextID in
                        ActivityPickerModel(contextID: contextID, contexts: [], canChangeContext: false, repository: catalog, cache: cache, teacherID: teacherID, makeSuggestions: makeSuggestions)
                    })
                }, recovery: live, makeEditor: { id in
                    TimeEditorViewModel(sessionID: id, service: recoveryEditorService, makePicker: { contextID in
                        ActivityPickerModel(contextID: contextID, contexts: [], canChangeContext: false, repository: catalog, cache: cache, teacherID: teacherID, makeSuggestions: makeSuggestions)
                    })
                }, makeSuggestions: makeSuggestions)
            }, makeHistory: {
                let teacherID = try await authentication.teacherID()
                let remote = DefaultRemoteSessionRepository(authentication: authentication, baseURL: configuration.trackingBaseURL, teacherID: teacherID)
                let suggestions = DefaultActivitySuggestionRepository(authentication: authentication, baseURL: configuration.trackingBaseURL, teacherID: teacherID)
                let loader = DefaultHistoryPageLoader(remote: remote, local: tracking, teacherID: teacherID)
                let editorService = DefaultSessionTimeEditorService(teacherID: teacherID, authentication: authentication,
                    tracking: tracking, drafts: tracking, validator: DefaultSessionEditActivityValidator(cache: cache), sync: sync,
                    conflicts: DefaultSessionConflictService(teacherID: teacherID, authentication: authentication, tracking: tracking, remote: remote))
                return HistoryViewModel(repository: tracking, teacherID: teacherID, cache: cache, pageLoader: loader, makeEditor: { sessionID in
                    TimeEditorViewModel(sessionID: sessionID, service: editorService, makePicker: { contextID in
                        ActivityPickerModel(contextID: contextID, contexts: [], canChangeContext: false,
                            repository: catalog, cache: cache, teacherID: teacherID, makeSuggestions: { contextID, categories in
                                ActivitySuggestionsViewModel(contextID: contextID, categories: categories, repository: suggestions)
                            })
                    })
                })
            }, makeProfile: {
                let teacherID = try await authentication.teacherID()
                await dailyReminder.activate(teacherID: teacherID)
                let healthService = DefaultHealthProfileService(teacherID: teacherID, reader: healthReader,
                                                                repository: healthRepository, sync: healthSync,
                                                                background: healthBackground)
                return ProfileViewModel(
                    service: DefaultProfileService(teacherID: teacherID, authentication: authentication,
                        onboarding: onboarding, contexts: contexts, tracking: tracking),
                    healthService: healthService,
                    reminderService: dailyReminder.service(teacherID: teacherID)
                )
            }))
        } catch {
            syncCoordinator = nil
            connectivityMonitor = nil
            backgroundSync = nil
            healthBackground = nil
            dailyReminder = nil
            _model = State(initialValue: nil)
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let model {
                    AuthenticationRootView(model: model)
                } else {
                    ContentUnavailableView("Configuración no disponible", systemImage: "exclamationmark.triangle", description: Text("No fue posible iniciar TeachLog con la configuración de esta versión."))
                }
            }
            .tint(colorScheme == .dark ? TeachLogColors.darkPrimary : TeachLogColors.lightPrimary)
            .task {
                await syncCoordinator?.enteredForeground()
                await dailyReminder?.rescheduleForActiveUser()
            }
            .task { await healthBackground?.startIfConfigured() }
            .onChange(of: scenePhase) { previous, phase in
                if AppLifecyclePolicy.shouldSynchronize(from: previous, to: phase) {
                    Task {
                        await syncCoordinator?.enteredForeground()
                        await dailyReminder?.rescheduleForActiveUser()
                    }
                }
                if phase == .background { backgroundSync?.schedule() }
            }
        }
    }
}
