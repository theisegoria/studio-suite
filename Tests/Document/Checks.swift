import AppKit
import Foundation
import SwiftUI
import StudioKit

private func check(_ value: Bool,_ message: String) throws {
    guard value else { throw HistoryError(verbatim:message) }
}

/// Each app draws the sample here when a script asks for a launch check.
enum Renderer { static func verifySample(_: Project) {} }

@MainActor @main struct DocumentChecks {
    static func host(_ document: StudioDocument) -> (NSDocument,UndoManager) {
        let owner = NSDocument()
        let undo = UndoManager()
        owner.undoManager = undo
        document.attachHistory(undo,document:owner)
        return (owner,undo)
    }

    static func save(_ document: StudioDocument) async throws -> Data {
        let snapshot = try await document.snapshot(contentType:.json)
        return try snapshot.encoded()
    }

    /// An example opens as a new, clean document with nothing to undo, and behaves like any other one.
    static func checkExample() async throws {
        var project = Project()
        project.name = "Example"
        let plain = try project.encoded()
        let document = StudioDocument(example:try StudioDocumentSnapshot(data:plain))
        let (owner,undo) = host(document)
        try check(document.project == project && !owner.isDocumentEdited && !undo.canUndo,"An example did not open clean")
        try check(try await save(document) == plain,"Opening an example changed its bytes")
        project.name = "Edited"
        document.change(project,undo:undo,name:"Rename")
        try check(document.offerHistory && undo.undoCount == 1,"An example's first edit did not offer to keep history")
        document.enableHistory()
        let kept = StudioDocument(example:try StudioDocumentSnapshot(data:try await save(document)))
        let (_,restored) = host(kept)
        try check(kept.history?.enrolled == true && restored.undoCount == 1,"An example lost its saved history")
        project.name = "Edited again"
        kept.change(project,undo:restored,name:"Rename again")
        try check(!kept.offerHistory,"An example that keeps history offered it again")
        print("Example · opens clean, unchanged bytes, saved history kept")
    }

    static func checkHistory(_ base: URL) async throws {
        let original = try Project().encoded()
        let document = StudioDocument()
        try await document.apply(snapshot:StudioDocumentSnapshot(data:original),previous:nil)
        let (hostDocument,undo) = host(document)
        try check(!hostDocument.isDocumentEdited && !undo.canUndo,"Legacy open should remain clean")
        try check(try await save(document) == original,"Opening a legacy file enrolled it")
        document.change(document.project,undo:undo,name:"No Op")
        try check(!document.offerHistory && !undo.canUndo,"No-op produced a prompt or step")
        for i in 1...4 {
            var next = document.project
            next.name = "Version \(i)"
            document.change(next,undo:undo,name:"Edit \(i)")
            try check(document.offerHistory == (i == 1),"Upgrade notice repeated or did not appear")
            if i == 1 {
                try check(try await save(document) == next.encoded(),"Opt-out did not preserve plain bytes")
                document.enableHistory()
                try check(!document.offerHistory && document.history?.enrolled == true,"Opt-in failed")
            }
        }
        try check(hostDocument.isDocumentEdited && undo.undoCount == 4,"Incorrect initial native undo count")
        undo.undo()
        undo.undo()
        try check(document.project.name == "Version 2" && document.history?.cursor == 2,"Live undo failed")
        let bytes = try await save(document)
        let url = base.appendingPathComponent("Example.hapticrules")
        try bytes.write(to:url)
        let move = base.appendingPathComponent("Copied.hapticrules")
        try FileManager.default.copyItem(at:url,to:move)
        try check(try Project.read(bytes) == document.project,"Legacy payload reader changed")
        let reopened = StudioDocument()
        try await reopened.apply(snapshot:StudioDocumentSnapshot(data:Data(contentsOf:move)),previous:nil)
        let (owner,manager) = host(reopened)
        reopened.attachHistory(manager,document:owner)
        try check(!owner.isDocumentEdited && !owner.hasUnautosavedChanges,"Hydration marked the reopened document dirty")
        try check(manager.undoCount == 2 && manager.redoCount == 2,"Wrong counts after opening")
        try check(manager.undoActionName == "Edit 2" && manager.redoActionName == "Edit 3","Wrong native menu titles")
        try check(try await save(reopened) == bytes,"Restoring split undo/redo changed archive bytes")
        manager.redo()
        try check(owner.isDocumentEdited && reopened.project.name == "Version 3","Redo did not make a real document edit")
        manager.undo()
        try check(!owner.isDocumentEdited && reopened.project.name == "Version 2","Undo did not return to save point")
        manager.undo()
        manager.undo()
        try check(try reopened.project.encoded() == original && !manager.canUndo,"First project bytes changed")
        for _ in 0..<4 { manager.redo() }
        try check(reopened.project.name == "Version 4" && !manager.canRedo,"Redo did not reach the final state")
        manager.undo()
        var branch = reopened.project
        branch.name = "Branch"
        reopened.change(branch,undo:manager,name:"New Branch")
        try check(!manager.canRedo && reopened.history?.redoName == nil && manager.undoActionName == "New Branch","Redo branch survived an edit")
        let pin = base.appendingPathComponent("asset.dat")
        try Data([1,2,3]).write(to:pin)
        let ref = try HistoryReference.make(file:pin,relativeTo:move,kind:"data",role:"model")
        reopened.addReference(ref)
        try Data([1,2,4]).write(to:pin)
        try check(ref.status(relativeTo:move) == "changed","Stale reference went undetected")
        let refreshed = try ref.relink(file:pin,relativeTo:move)
        reopened.addReference(refreshed)
        try check(reopened.history?.references == [refreshed],"Relinking failed")
        manager.undo()
        try check(reopened.history?.references == [ref],"Undo lost the previous pin")
        manager.redo()
        reopened.removeReference(role:"model")
        try check(reopened.history?.references.isEmpty == true,"Unlink failed")
        try reopened.history?.verify()
        print("Native document · clean reopen, 2 undo / 2 redo, Edit 2 / Edit 3, save point, branch and relink passed")
        let kept = try reopened.project.encoded()
        reopened.gameLink.automatic = true
        reopened.gameLink.saved(reopened.project)
        let deadline = ContinuousClock.now + .seconds(5)
        while reopened.gameLink.receipt == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for:.milliseconds(20))
        }
        guard let ticket = reopened.gameLink.receipt else { throw HistoryError("No Link receipt") }
        let channel = try StudioLink.directory("preview")
        try check(try Data(contentsOf:channel.appendingPathComponent(ticket.path)) == kept,
                  "Studio Link received history instead of the current project")
        print("Link · emitted only current payload bytes")
        reopened.setHistoryBudget(original.count+kept.count)
        try check(reopened.historyIssue == nil && reopened.history?.storedBytes == original.count+kept.count,"Budget or unique data mismatch")
        try check(manager.undoCount == reopened.history?.cursor,"Pruned native registrations left stale steps")
        let after = try StudioDocumentSnapshot(data:await save(reopened))
        try check(try after.history.originalData() == original && after.history.current == kept,"Pruning lost original or current")
        print("Archive · inline copy, original and current pinned, pruned undo limit passed")
        let other = NSObject()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget:other) { [weak manager] target in
            manager?.registerUndo(withTarget:target) { _ in }
        }
        manager.setActionName("Edit Text")
        manager.endUndoGrouping()
        manager.undo()
        let count = manager.redoCount
        reopened.setHistoryBudget(HistoryTimeline.maximumBudget)
        try check(count > 0 && manager.redoCount == count && manager.redoActionName == "Edit Text","Lost independent redo")
        print("Budget metadata · unrelated redo preserved")
    }

    static func checkNativeScope() async throws {
        var project = Project()
        let original = try project.encoded()
        var history = try HistoryTimeline(data:original,tool:Studio.cli)
        history.enable()
        for i in 1...4 {
            project.name = "Stage \(i)"
            try history.record(project.encoded(),op:project.name)
        }
        let complete = try history.encoded()
        let document = StudioDocument()
        try await document.apply(snapshot:StudioDocumentSnapshot(data:complete),previous:nil)
        let owner = NSDocument(), manager = UndoManager(), auxiliary = NSObject()
        manager.groupsByEvent = false
        owner.undoManager = manager

        // Auxiliary actions are deliberately given the same title as our own.
        // Identity must not depend on a localized title or a file's UUID.
        func auxiliaryStep() {
            manager.beginUndoGrouping()
            manager.registerUndo(withTarget:auxiliary) { [weak manager] target in
                manager?.registerUndo(withTarget:target) { _ in }
            }
            manager.setActionName("Stage 4")
            manager.endUndoGrouping()
        }
        auxiliaryStep()
        manager.undo()
        document.attachHistory(manager,document:owner)
        try check(document.historyRestorePending && manager.redoCount == 1,"Existing redo was consumed during hydration")
        manager.removeAllActions(withTarget:auxiliary)
        manager.disableUndoRegistration()
        document.attachHistory(manager,document:owner)
        try check(document.historyRestorePending && manager.undoCount == 0,"Disabled registration lost pending hydration")
        manager.enableUndoRegistration()
        manager.beginUndoGrouping()
        document.retryHistory(manager)
        try check(document.historyRestorePending,"Restoration entered an open edit group")
        manager.endUndoGrouping()
        manager.removeAllActions()
        document.attachHistory(manager,document:owner)
        document.retryHistory(manager)
        try check(!document.historyRestorePending && manager.undoCount == 4,"Retried hydration was lost or duplicated")

        auxiliaryStep()
        let previous = manager.undoCount
        document.performHistoryMove(manager,backwards:true)
        try check(document.historyIssue != nil && manager.undoCount == previous && document.history?.cursor == 4,
                  "Project undo consumed an unrelated action")
        document.historyIssue = nil
        manager.undo()
        document.performHistoryMove(manager,backwards:false)
        try check(document.historyIssue != nil && manager.redoCount == 1,"Project redo consumed an unrelated action")
        document.historyIssue = nil
        manager.removeAllActions(withTarget:auxiliary)

        let budget = original.count + history.current.count
        let before = try await save(document)
        manager.beginUndoGrouping()
        document.setHistoryBudget(budget)
        try check(document.historyIssue != nil && document.history == history,"Pruning committed inside an active group")
        manager.endUndoGrouping()
        document.historyIssue = nil
        try check(try await save(document) == before,"Blocked pruning changed the document snapshot")
        document.setHistoryBudget(budget)
        try check(document.history?.steps.isEmpty == true && manager.undoCount <= 1,"Pruning left stale callbacks")
        try check(document.historyIssue == nil,"Safe pruning failed after closing a group")

        // A limited host must split the full redo stack at the saved cursor
        // before applying its native cap to the undo side.
        for limit in [1,2] {
            for cursor in 0...4 {
                var split = history
                for _ in cursor..<4 { try split.undo() }
                let bytes = try split.encoded()
                let reopened = StudioDocument()
                try await reopened.apply(snapshot:StudioDocumentSnapshot(data:bytes),previous:nil)
                let host = NSDocument(), native = UndoManager()
                native.levelsOfUndo = limit
                host.undoManager = native
                reopened.attachHistory(native,document:host)
                try check(native.levelsOfUndo == limit && native.undoCount == min(cursor,limit),
                          "Native undo limit was changed or ignored")
                try check(native.redoCount == 4-cursor && native.redoActionName == (split.redoName ?? ""),
                          "Limited manager restored the wrong redo operation")
                try check(native.undoActionName == (split.undoName ?? "") && !host.isDocumentEdited,
                          "Limited manager restored the wrong undo operation or dirtied the document")
                if cursor < 4 {
                    reopened.performHistoryMove(native,backwards:false)
                    try check(reopened.project.name == "Stage \(cursor+1)" && reopened.historyIssue == nil,
                              "Limited manager redid the wrong edit")
                    reopened.performHistoryMove(native,backwards:true)
                    try check(try await save(reopened) == bytes,"Project undo did not restore the saved cursor")
                }
            }
        }
        print("Native undo scope · deferred restoration, unrelated actions, safe pruning and 10 capped cursor states passed")
    }

    static func main() async {
        do {
            try await checkExample()
            try await checkHistory(URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true))
            try await checkNativeScope()
        }
        catch {
            FileHandle.standardError.write(Data("FAIL · \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
