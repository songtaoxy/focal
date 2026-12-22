import FocalCore
import Foundation

extension SpaceSession {
    func performUnifiedUndo(filePath: String?, scope: String?) async throws -> ByteUndoEntry? {
        if filePath == nil, let source = undoSourceStack.last {
            switch source {
            case .pathC:
                if let entry = try await pathCUndo.undo(scope: scope) {
                    undoSourceStack.removeLast()
                    redoSourceStack.append(.pathC)
                    _ = try await syncPathCRepository()
                    return entry.toSummaryEntry()
                }
            case .byte:
                await bindReindexHandlerForUnifiedUndo()
                if let entry = try await undoController.undo(filePath: nil, scope: scope) {
                    undoSourceStack.removeLast()
                    redoSourceStack.append(.byte)
                    return entry
                }
            }
            undoSourceStack.removeLast()
        }
        if filePath == nil, let entry = try await pathCUndo.undo(scope: scope) {
            redoSourceStack.append(.pathC)
            _ = try await syncPathCRepository()
            return entry.toSummaryEntry()
        }
        await bindReindexHandlerForUnifiedUndo()
        if let entry = try await undoController.undo(filePath: filePath, scope: scope) {
            redoSourceStack.append(.byte)
            return entry
        }
        return nil
    }

    func performUnifiedRedo(filePath: String?, scope: String?) async throws -> ByteUndoEntry? {
        if filePath == nil, let source = redoSourceStack.last {
            switch source {
            case .pathC:
                if let entry = try await pathCUndo.redo(scope: scope) {
                    redoSourceStack.removeLast()
                    undoSourceStack.append(.pathC)
                    _ = try await syncPathCRepository()
                    return entry.toSummaryEntry()
                }
            case .byte:
                await bindReindexHandlerForUnifiedUndo()
                if let entry = try await undoController.redo(filePath: nil, scope: scope) {
                    redoSourceStack.removeLast()
                    undoSourceStack.append(.byte)
                    return entry
                }
            }
            redoSourceStack.removeLast()
        }
        if filePath == nil, let entry = try await pathCUndo.redo(scope: scope) {
            undoSourceStack.append(.pathC)
            _ = try await syncPathCRepository()
            return entry.toSummaryEntry()
        }
        await bindReindexHandlerForUnifiedUndo()
        if let entry = try await undoController.redo(filePath: filePath, scope: scope) {
            undoSourceStack.append(.byte)
            return entry
        }
        return nil
    }

    func combinedUndoState(filePath: String?, scope: String?) async -> ByteUndoState {
        let byteState = await undoController.state(filePath: filePath, scope: scope)
        if filePath != nil { return byteState }
        let pathCState = await pathCUndo.state(scope: scope)
        let latestUndoLabel: String?
        if let last = undoSourceStack.last {
            latestUndoLabel = last == .pathC ? pathCState.latestUndoLabel : byteState.latestUndoLabel
        } else {
            latestUndoLabel = pathCState.latestUndoLabel ?? byteState.latestUndoLabel
        }
        let latestRedoLabel: String?
        if let last = redoSourceStack.last {
            latestRedoLabel = last == .pathC ? pathCState.latestRedoLabel : byteState.latestRedoLabel
        } else {
            latestRedoLabel = pathCState.latestRedoLabel ?? byteState.latestRedoLabel
        }
        return ByteUndoState(
            canUndo: byteState.canUndo || pathCState.canUndo,
            canRedo: byteState.canRedo || pathCState.canRedo,
            undoCount: byteState.undoCount + pathCState.undoCount,
            redoCount: byteState.redoCount + pathCState.redoCount,
            latestUndoLabel: latestUndoLabel,
            latestRedoLabel: latestRedoLabel
        )
    }

    private func bindReindexHandlerForUnifiedUndo() async {
        await undoController.setReindexHandler { [weak self] _, relativePath, data in
            guard let self else { return }
            try await self.reindexFile(relativePath: relativePath, content: data)
        }
    }
}
