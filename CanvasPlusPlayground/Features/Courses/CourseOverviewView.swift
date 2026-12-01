//
//  CourseOverviewView.swift
//  CanvasPlusPlayground
//
//  Created by Ivan Li on 4/13/26.
//

import SwiftUI

struct CourseOverviewView: View {
    @Environment(ProfileManager.self) private var profileManager

    let course: Course

    @State private var gradesVM: GradesViewModel
    @State private var expandedSections: Set<NavigationModel.CoursePage> = []
    @State private var showTodoCreation = false
    @State private var showEditSections = false
    @State private var sectionStore: CourseSectionStore
    @State private var meetings: [CanvasCourseScheduleMeeting] = []
    @State private var isWide = false

    init(course: Course) {
        self.course = course
        self._sectionStore = State(initialValue: CourseSectionStore(courseID: course.id))
        self._gradesVM = State(initialValue: GradesViewModel(courseId: course.id))
    }

    // MARK: - Subtitle

    /// e.g. "CS 1332 A | 3:30 – 4:45 PM"; just the course code when no meeting time is known.
    private var subtitle: String {
        let code = course.courseCode?.replacingOccurrences(of: "-", with: " ") ?? ""
        // shortcut: shows the first meeting's time only; courses whose meetings differ (e.g. recitations) need per-day times
        guard let interval = meetings.first?.interval(on: .now) else { return code }
        let time = (interval.start..<interval.end).formatted(.interval.hour().minute())
        return code.isEmpty ? time : "\(code) | \(time)"
    }

    // MARK: - Body

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                CourseTabBar(course: course)
                    .padding(.bottom, 4)

                if isWide {
                    // Mac only: Grade and To-Do move to a side column once there's room for both.
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) {
                            sections
                        }
                        VStack(spacing: 16) {
                            if showsGradeWidget {
                                CourseGradeWidget(course: course, isStacked: true)
                            }
                            CourseToDoWidget(course: course)
                        }
                        .frame(width: 340)
                    }
                } else {
                    CourseToDoWidget(course: course)
                    if showsGradeWidget {
                        CourseGradeWidget(course: course)
                    }
                    sections
                }
            }
            .padding()
        }
        #if os(macOS)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 900 } action: { isWide = $0 }
        #endif
        .contentMargins(.bottom, 72, for: .scrollContent)
        .overlay(alignment: .bottomTrailing) {
            Button {
                showTodoCreation = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 52, height: 52)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New To-Do")
            #if os(macOS)
            // Popover so clicking outside dismisses; macOS sheets are window-modal
            .popover(isPresented: $showTodoCreation) {
                CourseTodoCreationSheet(course: course)
            }
            #endif
            .padding(24)
        }
        #if !os(macOS)
        .sheet(isPresented: $showTodoCreation) {
            CourseTodoCreationSheet(course: course)
        }
        #endif
        .courseGradientBackground(
            courses: [course],
            isActive: course.rgbColors != nil,
            backgroundStyle: .grouped,
            showIcon: true
        )
        .tint(course.rgbColors?.color)
        .navigationTitle(course.displayName)
        .handleDeepLinks(for: course.id)
        .customizeCourseMenu(course: course, placement: .toolbar)
        .openInCanvasToolbarButton(.homepage(course.id))
        .toolbar {
            Button("Edit Sections…", systemImage: "rectangle.stack") { showEditSections = true }
        }
        .sheet(isPresented: $showEditSections) {
            #if os(macOS)
            // No NavigationStack on macOS: its toolbar title sits off-centre in a sheet.
            EditCourseSectionsView(store: sectionStore, course: course)
                .frame(width: 420, height: 520)
            #else
            NavigationStack {
                EditCourseSectionsView(store: sectionStore, course: course)
            }
            #endif
        }
        .task(id: course.id) {
            meetings = (try? await GTSchedulerParser.shared.getCanvasCourseScheduleMeetings(course: course).meetings) ?? []
        }
        .task {
            await gradesVM.getEnrollments(currentUserID: profileManager.currentUser?.id)
        }
    }

    // MARK: - Sections

    private var visibleSections: [NavigationModel.CoursePage] {
        sectionStore.layout.visiblePages(
            available: NavigationModel.CoursePage.available(for: course),
            tabsLoaded: !course.tabs.isEmpty
        )
    }

    private var showsGradeWidget: Bool {
        CoursePreviewSelection.showsGradeCard(pages: visibleSections)
    }

    /// The student's chosen sections; Announcements and Calendar keep their full Home widgets.
    @ViewBuilder
    private var sections: some View {
        if visibleSections.isEmpty {
            ContentUnavailableView {
                Label("No Sections", systemImage: "rectangle.stack")
                    .lineLimit(2)
            } actions: {
                Button("Edit Sections…") { showEditSections = true }
            }
        }
        ForEach(visibleSections, id: \.self) { page in
            switch page {
            case .announcements:
                AnnouncementOverviewView(course: course)
            case .calendar:
                CalendarOverviewView(course: course, meetings: meetings)
            default:
                CourseSectionRow(
                    page: page,
                    course: course,
                    gradesVM: gradesVM,
                    expandedSections: $expandedSections
                )
            }
        }
    }
}
