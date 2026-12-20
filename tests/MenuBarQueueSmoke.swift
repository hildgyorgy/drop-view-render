// Compile with model sources into a temporary .app containing adapter resources.
// Pass a small GLB. This checks the menu panel's explicit per-scene scheduling.
import Foundation

@main
struct MenuBarQueueSmoke {
    @MainActor
    static func main() async throws {
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dvr-menu-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = RenderQueueModel()
        for name in ["first", "second", "unrequested"] {
            let url = root.appendingPathComponent("\(name).glb")
            try FileManager.default.copyItem(at: source, to: url)
            model.add([url])
        }
        for index in model.jobs.indices {
            model.jobs[index].overridesResolution = true
            model.jobs[index].width = 64
            model.jobs[index].height = 48
            model.jobs[index].qualityProfile = .custom
            model.jobs[index].samples = 1
            model.jobs[index].usesDenoising = false
            model.jobs[index].usesAdaptiveSampling = false
        }
        let first = model.jobs[0].id
        let second = model.jobs[1].id
        let accepted = model.jobs[1].resolvedSettings
        model.renderScene(first)
        precondition(model.isRendering)
        model.renderScene(second)
        model.renderScene(second) // repeated click must not duplicate the job
        model.jobs[1].samples = 17 // accepted queue settings must remain immutable
        let deadline = Date().addingTimeInterval(150)
        while Date() < deadline && (model.isRendering || model.jobs[1].state == .queued) {
            try await Task.sleep(for: .milliseconds(100))
        }
        precondition(model.jobs[0].state == .finished, model.jobs[0].log)
        precondition(model.jobs[1].state == .finished, model.jobs[1].log)
        precondition(model.jobs[1].lastRunSettings == accepted)
        precondition(model.jobs[2].state == .queued && model.jobs[2].lastRunSettings == nil)
        precondition(!FileManager.default.fileExists(atPath: model.jobs[2].outputURL.path))
        print("PASS: two explicit scene renders, frozen queued settings, duplicate guard, unrelated scene stays idle")
    }
}
