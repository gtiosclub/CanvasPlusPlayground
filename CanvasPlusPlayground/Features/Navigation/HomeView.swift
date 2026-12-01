//
//  ContentView.swift
//  CanvasPlusPlayground
//
//  Created by Rahul on 9/6/24.
//

import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(ToDoListManager.self) private var toDoListManager
    @Environment(ProfileManager.self) private var profileManager
    @Environment(CourseManager.self) var courseManager
    @Environment(RemindersManager.self) private var remindersManager
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var isLoadingCourses = false
    @State var navigationModel = NavigationModel()
    @State var pendingSpotlightIdentifier: String?
    @State private var expandedCourses: Set<Course.ID> = []

    /// `List(selection:)` requires an optional binding, but `selectedTab` is non-optional.
    private var selectedTabBinding: Binding<NavigationModel.Tab?> {
        Binding(
            get: { navigationModel.selectedTab },
            set: { newValue in
                if let newValue {
                    navigationModel.selectedTab = newValue
                }
            }
        )
    }

    var body: some View {
        @Bindable var courseManager = courseManager
        @Bindable var navigationModel = navigationModel

        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                selectedTab: selectedTabBinding,
                expandedCourses: $expandedCourses
            )
        } detail: {
            DetailContainerView()
        }
        .tabViewStyle(.sidebarAdaptable)
        .globalAppBackground(courses: [])
        .overlay(alignment: .bottomTrailing) {
            if #available(iOS 26.0, macOS 26.0, *) {
                AssistantHost(navigationModel: navigationModel, courseManager: courseManager, toDoListManager: toDoListManager)
            }
        }
        .task {
            if AppEnvironment.isSandbox {
                await loadCourses()
                SandboxDataLoader.persistSandboxData()
                await SpotlightIndexer.shared.indexAllContent()
                drainPendingSpotlightDeepLink()
                await runBriefingIfDue()
                await SemanticIndexer.backfill()
            } else if !StorageKeys.hasCompletedOnboarding {
                navigationModel.showAuthorizationSheet = true
            } else if StorageKeys.needsAuthorization {
                navigationModel.showAuthorizationSheet = true
            } else {
                await loadCourses()
                await SpotlightIndexer.shared.indexAllContent()
                drainPendingSpotlightDeepLink()
                // Relative reminders follow due dates that moved since they were set.
                await remindersManager.refreshRelativeReminders(dueDate: RemindersManager.cachedDueDate(in: .shared))
                await runBriefingIfDue()
                await SemanticIndexer.backfill()
            }
        }
        .sheet(isPresented: $navigationModel.showAuthorizationSheet) {
            Task {
                await loadCourses()
                drainPendingSpotlightDeepLink()
            }
        } content: {
            if !StorageKeys.hasCompletedOnboarding {
                OnboardingFlowView()
            } else {
                NavigationStack {
                    SetupView()
                }
                .interactiveDismissDisabled()
            }
        }
        .sheet(isPresented: $navigationModel.showProfileSheet) {
            if let currentUser = profileManager.currentUser {
                NavigationStack {
                    ProfileView(
                        user: currentUser,
                        showCommonCourses: false
                    )
                }
            }
        }
        #if os(iOS)
        .sheet(isPresented: $navigationModel.showSettingsSheet) {
            SettingsView()
        }
        #endif
        .sheet(isPresented: $navigationModel.showSpotlightSearch) {
            SpotlightSearchView()
        }
        .background {
            Button("") {
                navigationModel.showSpotlightSearch = true
            }
            .keyboardShortcut("k", modifiers: .command)
            .hidden()
        }
        // Coming back to the app re-checks announcements (at most every few hours).
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !courseManager.activeCourses.isEmpty else { return }
            Task { await runBriefingIfDue() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSpotlightDeepLink)) { notification in
            guard let identifier = notification.userInfo?[SpotlightDeepLinkUserInfoKey.identifier] as? String else {
                return
            }
            if !handleSpotlightDeepLink(identifier) {
                pendingSpotlightIdentifier = identifier
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSpotlightSearch)) { _ in
            navigationModel.showSpotlightSearch = true
        }
        .environment(navigationModel)
    }

    private func loadCourses() async {
        isLoadingCourses = true

        if AppEnvironment.isSandbox {
            await courseManager.getSandboxedCourses()
            await profileManager.getSandboxedCurrentUserAndProfile()
            await toDoListManager.fetchSandboxedToDoItemCount()
        } else {
            async let coursesTask: Void = courseManager.getCourses()
            async let profileTask: Void = profileManager.getCurrentUserAndProfile()
            async let todoTask: Void = toDoListManager.fetchToDoItemCount()

            await (_, _, _) = (coursesTask, profileTask, todoTask)
        }

        isLoadingCourses = false
    }

    /// Checks recent announcements for dates that disagree with Canvas, at most every few hours.
    private func runBriefingIfDue() async {
        guard #available(iOS 26.0, macOS 26.0, *) else { return }

        let dataSource = CanvasCacheAgentDataSource(courseManager: courseManager, toDoListManager: toDoListManager)
        await BriefingConflictFinder.shared.runIfDue(source: CanvasBriefingSource(dataSource: dataSource))
        await BriefingFeed.shared.rebuild(courseManager: courseManager, toDoListManager: toDoListManager)
    }
}

#Preview {
    HomeView()
        .environment(CourseManager())
        .environment(ProfileManager())
}
