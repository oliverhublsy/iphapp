import Foundation

@main
struct TrackBackupTests {
    enum UploadError: Error { case offline }

    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = "https://nas.example.test"
        let queue = PendingTrackBackups(server: server, root: root)

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let point = TrackPoint(lat: 1, lon: 2, timestamp: start.timeIntervalSince1970)
        let next = TrackPoint(lat: 1.001, lon: 2, timestamp: point.timestamp + 10)
        let partial = TrackSession(startedAt: start, points: [point])
        var first = partial
        first.points.append(next)
        let resumed = TrackSession(startedAt: start.addingTimeInterval(30), points: [next])
        let sessions = [first, resumed]

        // 两个同秒快照即使写入顺序反转也不能互相覆盖。切换 NAS 不得发送原服务器的文件。
        try queue.save(TrackBackup(sessions: sessions, exportedAt: start.addingTimeInterval(0.2)))
        try queue.save(TrackBackup(sessions: [first], exportedAt: start))
        let other = PendingTrackBackups(server: "https://other.example.test", root: root)
        try await other.uploadPending { _ in fatalError("跨服务器上传") }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var names: [String] = []
        do {
            try await queue.uploadPending { file in
                let data = try Data(contentsOf: file)
                let fields = try JSONSerialization.jsonObject(with: data) as! [String: Any]
                precondition(Set(fields.keys) == ["format", "exportedAt", "trackSessions"])
                let snapshot = try decoder.decode(TrackBackup.self, from: data)
                names.append(file.lastPathComponent)
                precondition(snapshot.trackSessions == (names.count == 1 ? [first] : sessions))
                if names.count == 2 { throw UploadError.offline }
            }
            fatalError("第二条应模拟断网失败")
        } catch UploadError.offline {}
        precondition(names.count == 2 && names[0] != names[1])

        // 重启后只重试未成功的文件，保留原名，上传成功后队列应为空。
        let reopened = PendingTrackBackups(server: server, root: root)
        var retried: [String] = []
        try await reopened.uploadPending { retried.append($0.lastPathComponent) }
        precondition(retried == [names[1]])
        try await reopened.uploadPending { _ in fatalError("已完成的备份不应重传") }

        // 合并可补齐录制中的短轨迹，重复导入和恢复旧备份均不丢点。
        let restored = TrackSession.merging(sessions, into: [partial])
        precondition(restored == sessions)
        precondition(TrackSession.merging(sessions, into: restored) == restored)
        precondition(TrackSession.merging([partial], into: restored) == restored)
        print("Track backup tests passed")
    }
}
