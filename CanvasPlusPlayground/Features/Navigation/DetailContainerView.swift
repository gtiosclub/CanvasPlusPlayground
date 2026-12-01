//
//  DetailContainerView.swift
//  CanvasPlusPlayground
//
//  Created by Ivan Li on 4/13/26.
//



import SwiftUI

struct DetailContainerView: View {
    @Environment(NavigationModel.self) private var navigationModel
    @Environment(CourseManager.self) private var courseManager

    var body: some View {
        #if os(macOS)
        ZStack {
            tabContent
                .id(navigationModel.selectedTab)
                .transition(SidebarTabTransition(
                    navigationModel: navigationModel,
                    courseOrder: (courseManager.favoritedCourses + courseManager.unfavoritedCourses).map(\.id)
                ))
        }
        .animation(.smooth(duration: 0.4), value: navigationModel.selectedTab)
        #else
        tabContent
        #endif
    }

    @ViewBuilder
    private var tabContent: some View {
        @Bindable var navigationModel = navigationModel

        switch navigationModel.selectedTab {
        case .dashboard:
            NavigationStack(path: $navigationModel.dashboardPath) {
                DashboardView()
                    .swipeEntrance(pushed: false)
                    .defaultNavigationDestination()
            }
        case let .course(courseID):
            if let course = courseManager.course(withID: courseID) {
                NavigationStack(path: $navigationModel.coursePath) {
                    CourseOverviewView(course: course)
                        .swipeEntrance(pushed: false)
                        .courseGradientBackground(courses: [course])
                        .toolbarBackground(.hidden, for: .automatic)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            BreadcrumbView()
                        }
                        .defaultNavigationDestination()
                }
                .id(courseID)
            } else {
                ContentUnavailableView("Course unavailable", systemImage: "folder")
            }
        case let .coursePage(courseID, page):
            if let course = courseManager.course(withID: courseID) {
                NavigationStack(path: $navigationModel.coursePath) {
                    CourseDetailView(course: course, coursePage: page)
                        .swipeEntrance(pushed: false)
                        .courseGradientBackground(courses: [course])
                        .toolbarBackground(.hidden, for: .automatic)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            BreadcrumbView()
                        }
                        .defaultNavigationDestination()
                }
                .id(courseID)
            } else {
                ContentUnavailableView("Course unavailable", systemImage: "folder")
            }
        case .allCourses:
            NavigationStack(path: $navigationModel.allCoursesPath) {
                CourseListView()
                    .defaultNavigationDestination()
            }
        case .search:
            ContentUnavailableView("Search", systemImage: "magnifyingglass")
        }
    }
}

#if os(macOS)
/// Sidebar moves follow the hierarchy: into a course or its page pushes from the trailing edge,
/// back up pops from the leading edge, and hops between unrelated rows slide vertically
/// in sidebar order (rows below come up from the bottom).
private struct SidebarTabTransition: Transition {
    enum Motion { case forward, back, down, up }

    // A reference, so the outgoing page reads the new selection when its removal runs.
    let navigationModel: NavigationModel
    let courseOrder: [Course.ID]

    func body(content: Content, phase: TransitionPhase) -> some View {
        let motion = motion(from: navigationModel.previousTab, to: navigationModel.selectedTab)
        // -1 while appearing, 1 while disappearing: the new page enters from one side and the old one leaves by the other.
        let travel = -phase.value * (motion == .forward || motion == .down ? 1 : -1)
        let isVertical = motion == .down || motion == .up

        content
            .visualEffect { content, proxy in
                content.offset(
                    x: isVertical ? 0 : travel * proxy.size.width,
                    y: isVertical ? travel * 40 : 0
                )
            }
            .opacity(isVertical ? 1 - abs(phase.value) : 1)
    }

    private func motion(from old: NavigationModel.Tab, to new: NavigationModel.Tab) -> Motion {
        if isAncestor(old, of: new) { return .forward }
        if isAncestor(new, of: old) { return .back }
        return sidebarPosition(new) > sidebarPosition(old) ? .down : .up
    }

    private func isAncestor(_ ancestor: NavigationModel.Tab, of tab: NavigationModel.Tab) -> Bool {
        switch (ancestor, tab) {
        case (.dashboard, .course), (.dashboard, .coursePage): true
        case let (.course(id), .coursePage(pageCourseID, _)): id == pageCourseID
        default: false
        }
    }

    private func sidebarPosition(_ tab: NavigationModel.Tab) -> (Int, Int) {
        switch tab {
        case let .course(id):
            (courseOrder.firstIndex(of: id) ?? 0, -1)
        case let .coursePage(id, page):
            (courseOrder.firstIndex(of: id) ?? 0, NavigationModel.CoursePage.allCases.firstIndex(of: page) ?? 0)
        default:
            (-1, -1)
        }
    }
}
#endif
