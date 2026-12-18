import Foundation
@testable import FreefallClient
import FreefallCore
import Testing
@testable import FreefallApp

private func step(_ id: String, _ line: String) -> Step {
    Step(id: id, line: line, text: line, status: .done)
}

@Test func aRestartedBrainStartsANewRecordForTheSameTaskID() {
    var tasks: [TaskRecord] = []
    let first = Date(timeIntervalSince1970: 1000)
    TaskBook.update(TaskUpdated(taskID: "1", state: "active", title: "open Google Chrome"), session: "s_a", mode: "background", in: &tasks, now: first)
    TaskBook.record(step("c_000000000001", "press cmd+space"), session: "s_a", in: &tasks)
    TaskBook.update(TaskUpdated(taskID: "1", state: "done", title: "open Google Chrome"), session: "s_a", mode: "background", in: &tasks, now: first.addingTimeInterval(5))

    // The brain restarts: task "1" and command c_000000000001 again.
    let second = Date(timeIntervalSince1970: 2000)
    TaskBook.update(TaskUpdated(taskID: "1", state: "active", title: "search YouTube"), session: "s_b", mode: "drive", in: &tasks, now: second)
    TaskBook.record(step("c_000000000001", "click 10 10"), session: "s_b", in: &tasks)
    TaskBook.update(TaskUpdated(taskID: "1", state: "done", title: "search YouTube"), session: "s_b", mode: "drive", in: &tasks, now: second.addingTimeInterval(3))

    #expect(tasks.count == 2)
    let new = tasks[0], old = tasks[1]
    #expect(new.id != old.id)
    #expect(new.title == "search YouTube" && new.mode == "drive" && new.started == second)
    #expect(new.ended == second.addingTimeInterval(3))
    #expect(new.steps.map(\.line) == ["click 10 10"])
    #expect(old.title == "open Google Chrome" && old.mode == "background" && old.started == first)
    #expect(old.ended == first.addingTimeInterval(5))
    #expect(old.steps.map(\.line) == ["press cmd+space"])
}

@Test func stepsAndClocksIgnoreStaleRecordsFromHistory() {
    // An older record (raw task id, no run) left "active" when the app quit.
    var tasks = [TaskRecord(id: "1", title: "old", state: "active", started: Date(timeIntervalSince1970: 0), mode: "background",
                            steps: [step("c_000000000001", "press cmd+space")])]
    TaskBook.record(step("c_000000000001", "type x"), session: "s_b", in: &tasks)
    #expect(tasks[0].steps.map(\.line) == ["press cmd+space"])
    #expect(TaskBook.stepIndex(cmd: "c_000000000001", session: "s_b", in: tasks) == nil)

    TaskBook.update(TaskUpdated(taskID: "1", state: "active", title: "new"), session: "s_b", mode: "drive", in: &tasks)
    TaskBook.record(step("c_000000000001", "type x"), session: "s_b", in: &tasks)
    #expect(tasks.count == 2)
    #expect(tasks[0].steps.map(\.line) == ["type x"])
    #expect(tasks[1].steps.map(\.line) == ["press cmd+space"])
    #expect(TaskBook.stepIndex(cmd: "c_000000000001", session: "s_b", in: tasks)! == (0, 0))
}

@Test func olderHistoryFilesStillLoad() throws {
    let json = """
    [{"id":"2","title":"open Google Chrome","state":"done","started":700000000,"ended":700000010,"mode":"background","notes":[],
      "steps":[{"id":"c_000000000001","line":"press cmd+space","text":"已按下 cmd+space","status":"done","ok":true,"via":"pid-events"}]}]
    """
    let tasks = try JSONDecoder().decode([TaskRecord].self, from: Data(json.utf8))
    #expect(tasks.count == 1 && tasks[0].id == "2" && tasks[0].run == nil && tasks[0].steps.count == 1)
}

@Test func taskHistoryRetainsOnlyNewestFinishedRunsWithoutDroppingPendingRuns() {
    let start = Date(timeIntervalSince1970: 1000)
    var tasks = (1...200).map { number in
        TaskRecord(id: String(number), title: "Finished", state: "done", started: start, ended: start, mode: "guide")
    }
    tasks += [
        TaskRecord(id: "active", run: "test/active", title: "Active", state: "active", started: start, mode: "guide"),
        TaskRecord(id: "queued", run: "test/queued", title: "Queued", state: "queued", started: start, mode: "guide"),
    ]
    TaskBook.update(TaskUpdated(taskID: "new", state: "done", title: "New"), session: "test", mode: "guide", in: &tasks, now: start)
    #expect(tasks.count == 202)
    #expect(tasks.first?.title == "New")
    #expect(!tasks.contains { $0.id == "200" })
    #expect(tasks.suffix(2).map(\.id) == ["active", "queued"])

    TaskBook.update(TaskUpdated(taskID: "active", state: "done", title: "Active"), session: "test", mode: "guide", in: &tasks, now: start)
    #expect(tasks.count == 201)
    #expect(tasks.last?.id == "queued")
}

@Test func anUnfinishedRecordOfAnEarlierSessionCountsTowardTheHistoryLimit() {
    let start = Date(timeIntervalSince1970: 1000)
    // The app quit mid-task last time: that record stays "active" for good.
    let stale = TaskRecord(id: "stale", run: "old/1", title: "Interrupted", state: "active", started: start, mode: "guide")
    var tasks = [stale] + (1...199).map { number in
        TaskRecord(id: String(number), title: "Finished", state: "done", started: start, ended: start, mode: "guide")
    }
    TaskBook.update(TaskUpdated(taskID: "a", state: "done", title: "A"), session: "new", mode: "guide", in: &tasks, now: start)
    #expect(tasks.count == 200 && tasks.contains { $0.id == "stale" })
    TaskBook.update(TaskUpdated(taskID: "b", state: "active", title: "B"), session: "new", mode: "guide", in: &tasks, now: start)
    #expect(tasks.count == 201)  // this session's active run is outside the limit
    TaskBook.update(TaskUpdated(taskID: "c", state: "done", title: "C"), session: "new", mode: "guide", in: &tasks, now: start)
    #expect(tasks.count == 201 && tasks.contains { $0.title == "B" })
    #expect(!tasks.contains { $0.id == "199" })
    for n in 0..<200 {
        TaskBook.update(TaskUpdated(taskID: "d\(n)", state: "done", title: "D"), session: "new", mode: "guide", in: &tasks, now: start)
    }
    #expect(!tasks.contains { $0.id == "stale" })
    #expect(tasks.contains { $0.title == "B" && $0.state == "active" })
}

@Test func markStoppedFinishesOnlyTheNamedSessionOrAllWhenNil() {
    let start = Date(timeIntervalSince1970: 1000)
    let end = Date(timeIntervalSince1970: 2000)
    var tasks = [
        TaskRecord(id: "a1", run: "s_a/1", title: "A active", state: "active", started: start, mode: "background"),
        TaskRecord(id: "a2", run: "s_a/2", title: "A queued", state: "queued", started: start, mode: "background"),
        TaskRecord(id: "a3", run: "s_a/3", title: "A done", state: "done", started: start, ended: start.addingTimeInterval(5), mode: "background"),
        TaskRecord(id: "b1", run: "s_b/1", title: "B active", state: "active", started: start, mode: "background"),
        TaskRecord(id: "legacy", run: nil, title: "Legacy active", state: "active", started: start, mode: "background"),
    ]
    #expect(TaskBook.markStopped(session: "s_a", in: &tasks, now: end))
    #expect(tasks[0].state == "stopped" && tasks[0].ended == end)
    #expect(tasks[1].state == "stopped" && tasks[1].ended == end)
    #expect(tasks[2].state == "done" && tasks[2].ended == start.addingTimeInterval(5))
    #expect(tasks[3].state == "active" && tasks[3].ended == nil)
    #expect(tasks[4].state == "active" && tasks[4].ended == nil)
    #expect(!TaskBook.markStopped(session: "s_a", in: &tasks, now: end))

    #expect(TaskBook.markStopped(session: nil, in: &tasks, now: end))
    #expect(tasks[3].state == "stopped" && tasks[3].ended == end)
    #expect(tasks[4].state == "stopped" && tasks[4].ended == end)
}

@MainActor
@Test func appStateIgnoresStaleActiveRecordsAndStopsSessionTasksOnDisconnect() throws {
    let suite = "ai.freefall.app.taskbook-current-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }

    let state = AppState(store: store)
    var saved: [[TaskRecord]] = []
    state.saveHistory = { tasks, _ in saved.append(tasks) }

    let start = Date(timeIntervalSince1970: 1000)
    state.tasks = [
        TaskRecord(id: "stale1", run: "s_old/1", title: "Old active", state: "active", started: start, mode: "background"),
        TaskRecord(id: "stale2", run: nil, title: "Legacy active", state: "active", started: start, mode: "background"),
    ]
    state.status = .connected
    state.brainSession = "s_now"
    // Stale active records from earlier sessions never show as current.
    #expect(state.current == nil)
    #expect(state.recent.map(\.id) == ["stale1", "stale2"])

    state.taskUpdated(TaskUpdated(taskID: "1", state: "active", title: "Current task"))
    #expect(state.current?.title == "Current task")
    #expect(state.current?.run == "s_now/1")
    #expect(state.recent.map(\.id) == ["stale1", "stale2"])

    // Disconnecting before task.updated("stopped") arrives marks the session's active task stopped.
    let s = ClientSession(config: SessionConfig())
    state.session = s
    state.wire(s)
    s.events.disconnected("The network connection was lost.")
    #expect(state.brainSession == nil)
    #expect(state.current == nil)
    let stopped = try #require(state.tasks.first { $0.run == "s_now/1" })
    #expect(stopped.state == "stopped" && stopped.ended != nil)
    #expect(saved.last?.first { $0.run == "s_now/1" }?.state == "stopped")
}
