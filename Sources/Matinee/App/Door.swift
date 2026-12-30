import AppKit
import MatineeCore

/// Where agents from outside come in: a socket file that only this user can open.
@MainActor final class Door {
    static let shared = Door()
    let server = MCPServer()

    private init() {
        server.appVersion = AppInfo.version
        server.tools = { StudioTools.forAgents }
        server.authorize = { name in
            await Gate.shared.ask("\(ToolCaller.outside(name)) wants to use Matinee", "It can open websites and apps on this Mac, press things in them and film them. It cannot pay, send or delete. You see all of it in this window.")
        }
        server.left = { id in Studio.shared.gone(ToolCaller.connection("", id).identity) }
    }

    func sync() {
        if Store.shared.settings.agents {
            do { try server.start(socketPath: AppInfo.home.appendingPathComponent("mcp.sock").path) } catch { NSLog("Matinee: agents cannot connect: \(error.localizedDescription)") }
        } else { server.stop() }
    }
}
