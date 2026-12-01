//
//  NavigationModel.swift
//  CanvasPlusPlayground
//
//  Created by Rahul on 10/25/24.
//

import SwiftUI

@Observable
class NavigationModel {
    enum Tab: Hashable {
        case allCourses // iPhone only
        case dashboard
        case search
        // macOS/iPadOS only — course overview and per-page tabs in the sidebar.
        // All course tabs share the same navigation path.
        case course(Course.ID)
        case coursePage(Course.ID, CoursePage)
    }

    enum CoursePage: String, CaseIterable, Codable {
        case home
        /// Ask your course (#600). Only offered on iOS/macOS 26.
        case ask
        case syllabus
        case assignments
        case files
        case announcements
        case grades
        case calendar
        case people
        case groups
        case quizzes
        case modules
        case pages

        var title: String {
            rawValue.capitalized
        }

        static let requiredTabs: Set<CoursePage> = [
            .people, .groups, .calendar
        ]

        var systemImageIcon: String {
            switch self {
            case .home:
                "house.fill"
            case .ask:
                "questionmark.bubble.fill"
            case .syllabus:
                "book.pages"
            case .files:
                "folder"
            case .assignments:
                "circle.inset.filled"
            case .calendar:
                "calendar"
            case .announcements:
                "bubble"
            case .grades:
                "graduationcap.fill"
            case .people:
                "person.crop.circle.fill"
            case .groups:
                "person.3.sequence.fill"
            case .quizzes:
                "questionmark.circle.fill"
            case .modules:
                "book.closed.circle.fill"
            case .pages:
                "doc.text.fill"
            }
        }

        /// Available pages for a course based on its loaded `course.tabs`.
        /// Mirrors `CourseView`'s filter but ignores `PickerService` (sidebar context).
        static func available(for course: Course) -> [CoursePage] {
            guard !course.tabs.isEmpty else { return [] }
            let availableTabs = Set(
                course.tabs.compactMap { CoursePage(rawValue: $0.label.lowercased()) }
            )
            return CoursePage.allCases.filter {
                if $0 == .ask { return isAskAvailable }
                return availableTabs.contains($0) || CoursePage.requiredTabs.contains($0)
            }
        }

        private static var isAskAvailable: Bool {
            if #available(iOS 26.0, macOS 26.0, *) { true } else { false }
        }
    }

    enum Destination: Hashable {
        case allAnnouncements
        case allToDos
        case pinnedItems
        case recentItems
        case today
        /// "Plan my week": the 21-day workload horizon and plan (#591).
        case crunch
        case course(Course)
        case coursePage(CoursePage, Course)
        case announcement(DiscussionTopic)
        case assignment(Assignment)
        case page(Page)
        case file(File, Course.ID)
        case folder(Folder, Course)
        case quiz(Quiz)
        case calendarEvent(CanvasCalendarEvent, Course)
        case allCalendar

        // TODO: Add top level views like all announcements, pinned items, etc

        // TODO: Add specific course items as needed.
        @ViewBuilder
        func destinationView() -> some View {
            switch self {
            case .course(let course):
                CourseOverviewView(course: course)
            case let .coursePage(coursePage, course):
                CourseDetailView(course: course, coursePage: coursePage)
            case .announcement(let announcement):
                CourseAnnouncementDetailView(announcement: announcement)
            case .assignment(let assignment):
                AssignmentDetailView(assignment: assignment)
            case .page(let page):
                PageView(page: page)
            case let .file(file, courseID):
                FileViewer(courseID: courseID, file: file)
            case let .folder(folder, course):
                FoldersPageView(course: course, folder: folder)
            case let .quiz(quiz):
                QuizDetailView(quiz: quiz)
            case .allAnnouncements:
                AllAnnouncementsView()
            case .allToDos:
                ToDoListView()
            case .pinnedItems:
                PinnedItemsView()
            case .recentItems:
                RecentItemsView()
            case .today:
                TodayView()
            case .crunch:
                CrunchView()
            case let .calendarEvent(event, course):
                CalendarEventDetailView(event: event, course: course)
            case .allCalendar:
                GlobalCalendarView()
            }
        }
        /// The course this destination is scoped to, if any.
        /// Used by descendants to inherit the course's gradient background.
        var associatedCourse: Course? {
            switch self {
            case .course(let course): course
            case .coursePage(_, let course): course
            case .folder(_, let course): course
            case .calendarEvent(_, let course): course
            default: nil
            }
        }

        var associatedCourseID: Course.ID? {
            switch self {
            case .assignment(let assignment): assignment.courseId?.asString
            case .announcement(let topic): topic.courseId
            case .page(let page): page.courseID
            case .quiz(let quiz): quiz.courseID
            case .file(_, let courseID): courseID
            default: nil
            }
        }

        // Computed displayTitle
        var displayTitle: String {
            switch self {
            case .allAnnouncements: "All Announcements"
            case .allToDos: "To-Do List"
            case .pinnedItems: "Pinned"
            case .recentItems: "Recent Items"
            case .today: "Today"
            case .crunch: "Plan My Week"
            case .allCalendar: "Calendar"
            case .course(let c): c.displayName
            case .coursePage(let page, _): page.title
            case .announcement(let a): a.title ?? "Announcement"
            case .assignment(let a): a.name
            case .page(let p): p.displayTitle
            case .file(let f, _): f.displayName
            case .folder(let f, _): f.name ?? "Folder"
            case .quiz(let q): q.title
            case .calendarEvent(let e, _): "Event"
            }
        }

    }

    // MARK: - Tab-based navigation
    var selectedTab: Tab = .dashboard {
        didSet {
            previousTab = oldValue
            // when switching tab, flush the course path, this is unique to mac and ipad
            let pops = popCount
            coursePath = NavigationPath()
            popCount = pops // a tab switch isn't a pop; the outgoing page must not slide
            courseDestinations = []
        }
    }

    /// The tab shown before `selectedTab`; picks the direction of the sidebar slide.
    private(set) var previousTab: Tab = .dashboard

    /// True when the last stack change was a push, so a newly built page slides in.
    /// False after pops and tab switches, so pages restored with a tab don't slide.
    private(set) var isPushing = false

    /// Bumped on every pop so the page it reveals can slide back in.
    private(set) var popCount = 0

    private func trackStackChange(from oldCount: Int, to newCount: Int) {
        isPushing = newCount > oldCount
        if newCount < oldCount { popCount += 1 }
    }

    // Each tab maintains its own NavigationPath (stack)
    var allCoursesPath = NavigationPath() { // for Tab.allCourses
        didSet { trackStackChange(from: oldValue.count, to: allCoursesPath.count) }
    }
    var dashboardPath = NavigationPath() {
        didSet { trackStackChange(from: oldValue.count, to: dashboardPath.count) }
    }

    // breadcrumbs support
    var allCoursesDestinations: [Destination] = []
    var dashboardDestinations: [Destination] = []
    var courseDestinations: [Destination] = []
    var coursePath = NavigationPath() { // for Tab.coursePage(id:page:)
        didSet { trackStackChange(from: oldValue.count, to: coursePath.count) }
    }

    var navigationPath: NavigationPath {
        set {
            switch selectedTab {
            case .allCourses: allCoursesPath = newValue
            case .dashboard: dashboardPath = newValue
            case .course, .coursePage: coursePath = newValue
            default: allCoursesPath = newValue
            }
        }
        get {
            switch selectedTab {
            case .allCourses: return allCoursesPath
            case .dashboard: return dashboardPath
            case .course, .coursePage: return coursePath
            default: return allCoursesPath
            }
        }
    }
    
    /// The shadow destination array for the currently active tab.
    private var currentDestinations: [Destination] {
        get {
            switch selectedTab {
            case .allCourses: allCoursesDestinations
            case .dashboard: dashboardDestinations
            case .course, .coursePage: courseDestinations
            default: allCoursesDestinations
            }
        }
        set {
            switch selectedTab {
            case .allCourses: allCoursesDestinations = newValue
            case .dashboard: dashboardDestinations = newValue
            case .course, .coursePage: courseDestinations = newValue
            default: allCoursesDestinations = newValue
            }
        }
    }

    /// Breadcrumb trail for the current tab.
    var breadcrumbs: [Destination] {
        currentDestinations
    }

    /// Push a destination onto the current navigation path.
    func push(_ destination: Destination) {
        navigationPath.append(destination)
        // Recording into currentDestinations happens via recordDestination()
        // called from defaultNavigationDestination's onAppear.
    }

    /// Called when a destination view appears. Keeps the breadcrumb
    /// trail in sync with the navigation path.
    func recordDestination(_ destination: Destination) {
        if currentDestinations.count < navigationPath.count {
            currentDestinations.append(destination)
        }
    }

    /// Trim the breadcrumb trail when the navigation path shrinks (back navigation).
    func trimBreadcrumbs(to count: Int) {
        if currentDestinations.count > count {
            currentDestinations = Array(currentDestinations.prefix(count))
        }
    }

    /// Pop to the root of the current navigation stack.
    func popToRoot() {
        currentDestinations = []
        navigationPath = NavigationPath()
    }

    /// Pop back to a specific breadcrumb index.
    func popToIndex(_ index: Int) {
        let keepCount = index + 1
        guard keepCount < currentDestinations.count else { return }
        currentDestinations = Array(currentDestinations.prefix(keepCount))

        // Rebuild NavigationPath from scratch
        var newPath = NavigationPath()
        for dest in currentDestinations {
            newPath.append(dest)
        }
        navigationPath = newPath
    }
    
    var showAuthorizationSheet = false
    var showProfileSheet = false
    #if os(iOS)
    var showSettingsSheet = false
    #endif
    var showSpotlightSearch = false
}
