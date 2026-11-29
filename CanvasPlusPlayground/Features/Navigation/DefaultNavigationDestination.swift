//  DefaultNavigationDestination.swift
//  CanvasPlusPlayground
//
//  Created by Steven Liu on 9/4/25.
//

import SwiftUI

extension View {
    /// Adds the default navigation destination logic for NavigationModel.Destination.
    /// Also keeps the breadcrumb trail in sync with the navigation path.
    func defaultNavigationDestination() -> some View {
        self.modifier(DefaultNavigationDestinationModifier())
    }
}

private struct DefaultNavigationDestinationModifier: ViewModifier {
    @Environment(NavigationModel.self) private var navigationModel
    @Environment(CourseManager.self) private var courseManager

    func body(content: Content) -> some View {
        content
            .navigationDestination(for: NavigationModel.Destination.self) { destination in
                let course = contextCourse(for: destination)

                destination.destinationView()
                    .swipeEntrance(pushed: navigationModel.isPushing)
                    .toolbarBackground(.hidden, for: .automatic)
                    .courseGradientBackground(
                        courses: course.map { [$0] } ?? [],
                        isActive: course != nil
                    )
                    .tint(course?.rgbColors?.color)
                    .onAppear {
                        navigationModel.recordDestination(destination)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        BreadcrumbView()
                    }
            }
            .onChange(of: navigationModel.navigationPath.count) { oldCount, newCount in
                if newCount < oldCount {
                    navigationModel.trimBreadcrumbs(to: newCount)
                }
            }
    }

    /// Resolves the course a destination belongs to:
    /// 1. The destination itself carries a Course (e.g. `.course`, `.coursePage`).
    /// 2. The destination's content carries a course ID — look it up in CourseManager
    ///    (e.g. an Assignment opened directly from To-Dos).
    /// 3. Walk back through the breadcrumb trail to inherit the ancestor's course
    ///    (e.g. an Assignment pushed from within a Course view).
    private func contextCourse(for destination: NavigationModel.Destination) -> Course? {
        if let course = destination.associatedCourse { return course }
        if let id = destination.associatedCourseID,
           let course = courseManager.course(withID: id) {
            return course
        }
        return navigationModel.breadcrumbs
            .reversed()
            .lazy
            .compactMap(\.associatedCourse)
            .first
    }
}

extension View {
    /// Slides a NavigationStack page in, since macOS swaps pages with no animation:
    /// from the trailing edge when it's pushed, and (in the main window's stacks) from the
    /// leading edge when a pop reveals it again. Pass `pushed: false` for a stack's root.
    func swipeEntrance(pushed: Bool = true) -> some View {
        #if os(macOS)
        modifier(SwipeEntranceModifier(startEdge: pushed ? .trailing : nil))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct SwipeEntranceModifier: ViewModifier {
    @Environment(NavigationModel.self) private var navigationModel: NavigationModel?

    /// The side the page is parked on while waiting to slide in; nil once it's in place.
    @State private var edge: Edge?

    init(startEdge: Edge?) {
        _edge = State(initialValue: startEdge)
    }

    func body(content: Content) -> some View {
        content
            .visualEffect { [edge] content, proxy in
                let distance = proxy.size.width * 0.3
                return content.offset(x: edge == .leading ? -distance : edge == .trailing ? distance : 0)
            }
            .opacity(edge == nil ? 1 : 0)
            .onAppear { slideIn() }
            // Covered pages stay alive with no onAppear when revealed, so pops are signalled by the model.
            // Every page below the top slides, but only the newly revealed one is visible.
            .onChange(of: navigationModel?.popCount) {
                edge = .leading
                DispatchQueue.main.async { slideIn() }
            }
    }

    private func slideIn() {
        withAnimation(.smooth(duration: 0.35)) { edge = nil }
    }
}
#endif
