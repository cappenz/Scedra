import SwiftUI

enum TaskEditorSession: Identifiable {
    case create(ScedraTask)
    case edit(ScedraTask)

    var id: UUID { task.id }

    var task: ScedraTask {
        switch self {
        case .create(let task), .edit(let task):
            return task
        }
    }

    var isNew: Bool {
        if case .create = self { return true }
        return false
    }

    /// Creating a task is not completing it. Keep the toggle on edit.
    var showsCompletedToggle: Bool { !isNew }
}

/// Starter rows for the empty Tasks tab. Titles become stored text once she saves.
enum TaskExample: String, CaseIterable, Identifiable {
    case callDentist
    case chemistryHomework
    case buyGroceries

    var id: String { rawValue }

    func makeTask() -> ScedraTask {
        switch self {
        case .callDentist:
            ScedraTask(
                title: ScedraString("Call dentist"),
                estimatedDurationMinutes: 10,
                allowedOverlaps: Set(TaskOverlapKind.compatibleHosts)
            )
        case .chemistryHomework:
            ScedraTask(
                title: ScedraString("Finish chemistry homework"),
                estimatedDurationMinutes: 45,
                allowedOverlaps: [],
                category: ScedraString("homework")
            )
        case .buyGroceries:
            ScedraTask(
                title: ScedraString("Buy groceries"),
                estimatedDurationMinutes: 30,
                location: ScedraString("grocery"),
                requiresTravel: true,
                allowedOverlaps: []
            )
        }
    }
}

struct TaskEditorView: View {
    let session: TaskEditorSession
    var busy: [TaskBusyBlock] = []
    var onSave: (ScedraTask) -> Void
    var onDelete: ((ScedraTask) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    @State private var draft: ScedraTask
    @State private var hasDeadline: Bool
    @State private var hasSchedule: Bool
    @State private var confirmDelete = false
    @State private var overlapAlert = false
    @State private var isSaving = false
    @State private var isResolvingLocation = false
    @State private var resolvedCaption: String?
    @State private var resolvedDisplayLine: String?
    @State private var locationNote: String?
    @State private var placeOptions: [PlaceOption] = []
    @State private var showsPlaceOptions = false
    @State private var isLoadingPlaceOptions = false
    @State private var resolveTask: Task<Void, Never>?
    @State private var placeResolver = PlaceResolver()

    private enum Field: Hashable {
        case title, notes, location, category
    }

    init(
        session: TaskEditorSession,
        busy: [TaskBusyBlock] = [],
        onSave: @escaping (ScedraTask) -> Void,
        onDelete: ((ScedraTask) -> Void)? = nil
    ) {
        self.session = session
        self.busy = busy
        self.onSave = onSave
        self.onDelete = onDelete
        let task = session.task
        _draft = State(initialValue: task)
        _hasDeadline = State(initialValue: task.deadline != nil)
        _hasSchedule = State(initialValue: task.isPlaced)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScedraTheme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        basicsCard
                        timingCard
                        placeCard
                        overlapCard
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .scedraDismissesKeyboard($focusedField)
            .scedraUsesSelectedTheme()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                editorHeader
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                saveFooter
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        focusedField = nil
                        ScedraKeyboard.resign()
                    }
                }
            }
            .alert("Delete this task?", isPresented: $confirmDelete) {
                Button("Delete task", role: .destructive) {
                    onDelete?(draft)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes “\(draft.title)” from Scedra.")
            }
            .alert("That time is taken", isPresented: $overlapAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("It overlaps another task or event. Nothing else will be moved. Pick a different time.")
            }
            .onAppear {
                if draft.hasPinnedPlace {
                    resolvedCaption = ScedraString("Saved pin")
                } else {
                    scheduleResolve()
                }
            }
            .onChange(of: draft.title) { _, _ in
                if !draft.hasPinnedPlace { scheduleResolve() }
            }
            .onDisappear {
                resolveTask?.cancel()
            }
        }
    }

    private var editorHeader: some View {
        HStack(alignment: .center) {
            Text(session.isNew ? "New task" : "Edit task")
                .font(.system(size: 30, weight: .regular, design: .serif))
                .foregroundStyle(ScedraTheme.purple)
            Spacer()
            Button("Cancel") { dismiss() }
                .font(.body.weight(.medium))
                .foregroundStyle(ScedraTheme.purple)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(ScedraTheme.background.ignoresSafeArea(edges: .top))
    }

    private var basicsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            labeledField("Title", text: $draft.title, field: .title, prompt: "What needs doing")
            labeledField("Notes", text: $draft.notes, field: .notes, prompt: "Notes (optional)", lines: 3...6)
            durationRow
            labeledField("Category", text: $draft.category, field: .category, prompt: "Category (optional)")
            if session.showsCompletedToggle {
                Toggle("Completed", isOn: $draft.isCompleted)
                    .tint(ScedraTheme.purple)
                    .font(.body.weight(.medium))
                    .foregroundStyle(ScedraTheme.deepPurple)
            }
            Toggle("Important", isOn: importanceBinding)
                .tint(ScedraTheme.purple)
                .font(.body.weight(.medium))
                .foregroundStyle(ScedraTheme.deepPurple)
        }
        .scedraCard()
    }

    private var timingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Deadline", isOn: $hasDeadline)
                .tint(ScedraTheme.purple)
                .onChange(of: hasDeadline) { _, on in
                    if on, draft.deadline == nil {
                        draft.deadline = Date()
                    }
                    if !on { draft.deadline = nil }
                }
            if hasDeadline {
                DatePicker(
                    "Deadline",
                    selection: deadlineBinding,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .tint(ScedraTheme.purple)
            }

            Toggle("Scheduled time", isOn: $hasSchedule)
                .tint(ScedraTheme.purple)
                .onChange(of: hasSchedule) { _, on in
                    if on {
                        if draft.scheduledStart == nil {
                            let start = Date().addingTimeInterval(TaskPlacementLeadTime.interval)
                            draft.applyPlacement(start: start)
                        }
                    } else {
                        draft.clearPlacementTimes()
                    }
                }
            if hasSchedule {
                DatePicker(
                    "Starts",
                    selection: scheduleStartBinding,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .tint(ScedraTheme.purple)
                DatePicker(
                    "Ends",
                    selection: scheduleEndBinding,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .tint(ScedraTheme.purple)
                Text("Changing this parks the task here. Scedra will not move anything else.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if scheduledSlotConflicts {
                    Text("That time overlaps another task or event. Leave 10 minutes on both sides.")
                        .font(.caption)
                        .foregroundStyle(ScedraTheme.conflict)
                }
            }
        }
        .font(.body.weight(.medium))
        .foregroundStyle(ScedraTheme.deepPurple)
        .scedraCard()
    }

    private var placeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            labeledField("Location", text: locationBinding, field: .location, prompt: "Location (optional)")
            locationResolutionRow
            Toggle("Requires travel", isOn: $draft.requiresTravel)
                .tint(ScedraTheme.purple)
                .font(.body.weight(.medium))
                .foregroundStyle(ScedraTheme.deepPurple)
        }
        .scedraCard()
    }

    @ViewBuilder
    private var locationResolutionRow: some View {
        if isResolvingLocation {
            HStack(spacing: 8) {
                ProgressView()
                    .tint(ScedraTheme.purple)
                Text(findingPlaceLabel)
            }
            .font(.caption)
            .foregroundStyle(ScedraTheme.purple)
        } else if draft.hasPinnedPlace {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(resolvedDisplayLine ?? draft.location)
                        .font(.body.weight(.medium))
                        .foregroundStyle(ScedraTheme.deepPurple)
                    Text(resolvedCaption ?? ScedraString("Nearby match"))
                        .font(.caption)
                        .foregroundStyle(ScedraTheme.purple)
                }
                if showsPlaceOptions {
                    taskPlaceOptionList(excluding: resolvedDisplayLine ?? draft.location)
                } else if !draft.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(ScedraString("Not this one?")) {
                        Task { await revealTaskPlaceOptions() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ScedraTheme.purple)
                    .buttonStyle(.plain)
                }
            }
        } else if showsPlaceOptions, !placeOptions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(ScedraString("Which one did you mean?"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ScedraTheme.purple)
                taskPlaceOptionList(excluding: nil)
                Text(ScedraString("Not listed? Add a street or town to the location."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else if let locationNote {
            Text(locationNote)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func taskPlaceOptionList(excluding displayLine: String?) -> some View {
        let choices = placeOptions.filter { $0.place.displayLine != displayLine }
        if isLoadingPlaceOptions {
            ProgressView()
                .tint(ScedraTheme.purple)
        } else if choices.isEmpty {
            Text(ScedraString("No other matches nearby — add a street or town to the location."))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(choices) { option in
                    Button {
                        chooseTaskPlace(option)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.place.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(ScedraTheme.deepPurple)
                                if !option.place.address.isEmpty {
                                    Text(option.place.address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            if let meters = option.meters {
                                Text(
                                    Measurement(value: meters, unit: UnitLength.meters).formatted(
                                        .measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1)))
                                    )
                                )
                                .font(.caption)
                                .foregroundStyle(ScedraTheme.purple)
                            }
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if option.id != choices.last?.id {
                        Divider()
                    }
                }
            }
            .padding(.horizontal, 10)
            .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func resetTaskPlaceOptions() {
        placeOptions = []
        showsPlaceOptions = false
        isLoadingPlaceOptions = false
    }

    private func revealTaskPlaceOptions() async {
        let query = TaskPlaceLookup.searchQuery(
            title: draft.title,
            location: draft.location,
            notes: draft.notes
        )
        let shown = resolvedDisplayLine
        showsPlaceOptions = true
        guard !placeOptions.contains(where: { $0.place.displayLine != shown }) else { return }
        isLoadingPlaceOptions = true
        let fresh = await placeResolver.lookup(query, ignoringMemory: true)
        guard TaskPlaceLookup.searchQuery(title: draft.title, location: draft.location, notes: draft.notes) == query else { return }
        placeOptions = fresh.options.filter { $0.place.hasUsablePin }
        isLoadingPlaceOptions = false
        if !placeOptions.isEmpty {
            AnalyticsManager.locationOptionsPresented(count: placeOptions.count)
        }
    }

    private func chooseTaskPlace(_ option: PlaceOption) {
        guard option.place.hasUsablePin else { return }
        let query = TaskPlaceLookup.searchQuery(
            title: draft.title,
            location: draft.location,
            notes: draft.notes
        )
        TaskPlaceLookup.apply(option.place, to: &draft)
        resolvedDisplayLine = option.place.displayLine
        resolvedCaption = ScedraString("Your pick")
        if !query.isEmpty {
            placeResolver.rememberChoice(option.place, for: query)
        }
        showsPlaceOptions = false
        locationNote = nil
        AnalyticsManager.locationOptionSelected()
    }

    private var findingPlaceLabel: String {
        let query = TaskPlaceLookup.searchQuery(
            title: draft.title,
            location: draft.location,
            notes: draft.notes
        )
        if PlaceResolver.placeAreaSplits(from: query).isEmpty {
            return ScedraString("Finding nearby…")
        }
        return ScedraString("Finding in that area…")
    }

    private var locationBinding: Binding<String> {
        Binding(
            get: { draft.location },
            set: { newValue in
                let previous = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
                draft.location = newValue
                draft.clearResolvedPin()
                resolvedCaption = nil
                resolvedDisplayLine = nil
                locationNote = nil
                resetTaskPlaceOptions()
                let next = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if previous.isEmpty, !next.isEmpty {
                    draft.requiresTravel = true
                }
                scheduleResolve()
            }
        )
    }

    private func scheduleResolve() {
        resolveTask?.cancel()
        let query = TaskPlaceLookup.searchQuery(
            title: draft.title,
            location: draft.location,
            notes: draft.notes
        )
        guard !query.isEmpty || PlaceMemory.shouldPreferMemory(title: draft.title, locationQuery: query) else {
            isResolvingLocation = false
            return
        }
        resolveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await resolveDraftPlace()
        }
    }

    private func resolveDraftPlace() async {
        let query = TaskPlaceLookup.searchQuery(
            title: draft.title,
            location: draft.location,
            notes: draft.notes
        )
        let lookingUp = !query.isEmpty
            || PlaceMemory.shouldPreferMemory(title: draft.title, locationQuery: query)
        if lookingUp { isResolvingLocation = true }
        locationNote = nil
        let updated = await TaskPlaceLookup.resolve(
            draft,
            savedPlace: { await placeResolver.resolvedSavedPlace(matching: $0) },
            maps: { phrase in
                let found = await placeResolver.lookup(phrase)
                placeOptions = found.options.filter { $0.place.hasUsablePin }
                return found.best
            }
        )
        guard !Task.isCancelled else { return }
        isResolvingLocation = false
        if updated.hasPinnedPlace {
            draft.locationLatitude = updated.locationLatitude
            draft.locationLongitude = updated.locationLongitude
            resolvedDisplayLine = updated.location
            resolvedCaption = ScedraString("Nearby match")
            showsPlaceOptions = false
            locationNote = nil
        } else if lookingUp {
            showsPlaceOptions = !placeOptions.isEmpty
            if showsPlaceOptions {
                AnalyticsManager.locationOptionsPresented(count: placeOptions.count)
            }
            locationNote = PlaceResolver.searchPlan(for: query).prefersNamedArea
                ? ScedraString("No match in that area — saving as entered")
                : ScedraString("No nearby match — saving as entered")
        }
    }

    private var overlapCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Can do during")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ScedraTheme.deepPurple)
            Text("Only driving, walking, waiting, or transit. Not class or a meeting.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(TaskOverlapKind.compatibleHosts) { kind in
                    overlapChip(kind)
                }
            }
        }
        .scedraCard()
    }

    private var durationRow: some View {
        HStack {
            Text("Duration")
                .font(.body.weight(.medium))
                .foregroundStyle(ScedraTheme.deepPurple)
            Spacer()
            Stepper(value: $draft.estimatedDurationMinutes, in: 5...480, step: 5) {
                Text("\(draft.estimatedDurationMinutes) min")
                    .font(.body.weight(.medium))
                    .foregroundStyle(ScedraTheme.deepPurple)
                    .monospacedDigit()
            }
        }
        .onChange(of: draft.estimatedDurationMinutes) { _, _ in
            if hasSchedule, let start = draft.scheduledStart {
                draft.applyPlacement(start: start)
            }
        }
    }

    private func labeledField(
        _ title: LocalizedStringKey,
        text: Binding<String>,
        field: Field,
        prompt: LocalizedStringKey,
        lines: ClosedRange<Int> = 1...1
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ScedraTheme.purple)
            TextField(title, text: text, prompt: Text(prompt), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(lines)
                .focused($focusedField, equals: field)
                .submitLabel(.done)
                .onSubmit {
                    focusedField = nil
                    ScedraKeyboard.resign()
                }
                .padding(12)
                .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func overlapChip(_ kind: TaskOverlapKind) -> some View {
        let selected = draft.allowedOverlaps.contains(kind)
        return Button {
            if selected {
                draft.allowedOverlaps.remove(kind)
            } else {
                draft.allowedOverlaps.insert(kind)
            }
        } label: {
            Text(kind.title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(selected ? ScedraTheme.purple : ScedraTheme.lavender.opacity(0.55), in: Capsule())
                .foregroundStyle(selected ? Color.white : ScedraTheme.deepPurple)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var saveFooter: some View {
        VStack(spacing: 10) {
            Button(action: save) {
                Text("Save task")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(canSave ? ScedraTheme.purple : ScedraTheme.lavender, in: Capsule())
                    .foregroundStyle(canSave ? Color.white : ScedraTheme.deepPurple.opacity(0.5))
            }
            .disabled(!canSave || isSaving)

            if !session.isNew, onDelete != nil {
                Button("Delete task", role: .destructive) {
                    confirmDelete = true
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .background(ScedraTheme.background.ignoresSafeArea(edges: .bottom))
    }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var deadlineBinding: Binding<Date> {
        Binding(
            get: { draft.deadline ?? Date() },
            set: { draft.deadline = $0 }
        )
    }

    private var importanceBinding: Binding<Bool> {
        Binding(
            get: { draft.importance == .important },
            set: { draft.importance = $0 ? .important : .normal }
        )
    }

    private func save() {
        var next = draft
        next.title = next.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.title.isEmpty else { return }
        if !hasDeadline { next.deadline = nil }
        if !hasSchedule {
            next.clearPlacementTimes()
        } else if let start = next.scheduledStart {
            if !TaskPlacement.manualSlotFits(next, start: start, busy: busy) {
                overlapAlert = true
                return
            }
            next.applyPlacement(start: start)
        }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false; isResolvingLocation = false }
            if let line = resolvedDisplayLine, next.hasPinnedPlace {
                next.location = line
                PlaceMemory.remember(
                    title: next.title,
                    location: line,
                    latitude: next.locationLatitude,
                    longitude: next.locationLongitude
                )
            } else if !next.hasPinnedPlace {
                isResolvingLocation = true
                next = await TaskPlaceLookup.resolve(next, using: placeResolver)
                isResolvingLocation = false
            }
            onSave(next)
            dismiss()
        }
    }

    private var scheduledSlotConflicts: Bool {
        guard hasSchedule, let start = draft.scheduledStart else { return false }
        return !TaskPlacement.manualSlotFits(draft, start: start, busy: busy)
    }

    private var scheduleStartBinding: Binding<Date> {
        Binding(
            get: { draft.scheduledStart ?? Date() },
            set: { draft.applyPlacement(start: $0) }
        )
    }

    private var scheduleEndBinding: Binding<Date> {
        Binding(
            get: { draft.scheduledEnd ?? Date().addingTimeInterval(draft.scheduledDuration) },
            set: { newEnd in
                let start = draft.scheduledStart ?? Date()
                guard newEnd > start else { return }
                let minutes = max(1, Int(newEnd.timeIntervalSince(start) / 60))
                draft.estimatedDurationMinutes = minutes
                draft.applyPlacement(start: start)
            }
        )
    }
}
