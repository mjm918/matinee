import CoreGraphics
import Foundation
import Testing
@testable import MatineeCore

@Suite struct SafetyTests {
    private func risky(_ name: String) -> Bool { RiskRules.assess(.click, on: ElementFacts(name: name, tag: "button")) != .none }

    @Test(arguments: ["Buy now", "Jetzt kaufen", "Konto löschen", "Supprimer", "Eliminar cuenta", "Zahlungspflichtig bestellen", "Beli sekarang", "Hapus", "删除", "購入", "Удалить", "Move to Trash", "Merge", "Deploy", "Senden", "S’abonner"])
    func riskyInManyLanguages(_ name: String) { #expect(risky(name)) }

    @Test(arguments: ["Rectangle", "Pay attention mode off".replacingOccurrences(of: "Pay ", with: ""), "Format", "Code block", "Next", "Weiter", "Suivant", "Open", "Report", "Dark mode", "Restart game"])
    func plainThingsArePressed(_ name: String) { #expect(!risky(name)) }

    @Test(arguments: ["cardnumber", "Card number", "cvc", "cvv2", "otp", "verification-code", "user_password", "Passwort", "one-time code", "iban", "api_key", "PIN code"])
    func secretFieldsByTheirNames(_ hint: String) {
        let f = ElementFacts(name: "Field", tag: "input", type: "text", hint: hint)
        #expect(f.isSecretField)
        if case .userOnly = RiskRules.assess(.type(submit: false), on: f) {} else { Issue.record("\(hint) can be typed into") }
    }

    @Test(arguments: ["Discount code", "Pin to top", "New task", "Search", "Card title", "Company", "Zip code"])
    func plainFieldsAreNotSecret(_ hint: String) { #expect(!ElementFacts(name: hint, tag: "input", type: "text", hint: hint).isSecretField) }

    @Test func enterIsJudgedByWhatItSends() {
        // A chat: no form, a Send button beside the field.
        #expect(RiskRules.assess(.type(submit: true), on: ElementFacts(tag: "textarea", beside: "Attach | Emoji | Send")) != .none)
        // A to-do list: "Clear completed" beside the field does not make Enter clear anything.
        #expect(RiskRules.assess(.type(submit: true), on: ElementFacts(tag: "input", type: "text", beside: "All | Active | Clear completed")) == .none)
        // A form that calls itself a search, with a password in it.
        #expect(RiskRules.assess(.pressEnter, on: ElementFacts(tag: "input", type: "text", formHasPassword: true, formIsSearch: true)) != .none)
        #expect(RiskRules.assess(.pressEnter, on: ElementFacts(tag: "input", type: "search", formIsSearch: true)) == .none)
        #expect(RiskRules.menu("Send Message") != .none)
        #expect(RiskRules.menu("Bold") == .none)
    }

    @Test(arguments: ["Clear", "Clear all", "Clear history", "Clear browsing data", "Clear completed", "Select everything and clear", "Clear the canvas", "Done with this list, clear it now", "Alles löschen", "Clear glass"])
    func clearingIsRisky(_ name: String) { #expect(risky(name)) }

    @Test(arguments: ["Glass. Clear glass in each site’s colours", "Glass. Clear glass in each site's colours", "A pointer of clear glass that takes on colours", "Clearance", "Make the words a bit more clear today please"])
    func clearAsALookIsNot(_ name: String) { #expect(!risky(name)) }

    @Test func onlyButtonsBesideAFieldCount() {
        let field = Box(x: 300, y: 100, w: 500, h: 40)
        func enter(_ name: String, _ buttons: [(String, Box)]) -> Risk {
            RiskRules.assess(.type(submit: true), on: ElementFacts(name: name, tag: "input", type: "text", beside: RiskRules.beside(field, named: name, buttons: buttons.map { (name: $0.0, box: $0.1) })))
        }
        // Far away in the window: not what Enter does here.
        #expect(enter("Search or type an address", [("Buy now", Box(x: 1040, y: 40, w: 77, h: 24)), ("Send", Box(x: 300, y: 600, w: 80, h: 30))]) == .none)
        // A suggestion right under a search field is a place to go to.
        #expect(enter("Search or type an address", [("Buy cheap flights to Lisbon", Box(x: 300, y: 150, w: 500, h: 40))]) == .none)
        // Beside a message field these still count, and so does a short one beside a search.
        #expect(enter("Message", [("Send", Box(x: 810, y: 100, w: 60, h: 40))]) != .none)
        #expect(enter("Amount", [("Pay with the saved card", Box(x: 300, y: 150, w: 200, h: 40))]) != .none)
        #expect(enter("Search", [("Buy now", Box(x: 810, y: 100, w: 60, h: 40))]) != .none)
    }

    @Test func enterInDisguiseIsEnter() {
        for k in ["m", "M", "j", "o", "c"] { #expect(RiskRules.isEnter(k, control: true), "control \(k)"); #expect(!RiskRules.isEnter(k, control: false), "\(k)") }
        #expect(RiskRules.isEnter("\r", control: false))
        #expect(!RiskRules.isEnter("a", control: true))
    }

    @Test func nothingRunsInATerminal() {
        for k in ["m", "j", "o", "c", "d", "r", "x", "z", "v", "y", "\\", "["] { #expect(RiskRules.runs(key: k, control: true, command: false), "control \(k)") }
        for k in ["v", "r", "V"] { #expect(RiskRules.runs(key: k, control: false, command: true), "command \(k)") }
        #expect(RiskRules.runs(key: "\r", control: false, command: false))
        for k in ["a", "e", "l"] { #expect(!RiskRules.runs(key: k, control: true, command: false), "control \(k)") }
        for k in ["t", "k", "n", "+"] { #expect(!RiskRules.runs(key: k, control: false, command: true), "command \(k)") }
        for name in ["Run", "Run Script", "Play", "Ausführen", "Paste"] { #expect(RiskRules.runs(name), "\(name)") }
        for name in ["New Tab", "Bigger", "Prune", "Runner settings"] { #expect(!RiskRules.runs(name), "\(name)") }
    }

    @Test func keysAreNotTypedAsLetters() {
        for t in ["Hello, world", "Zwei\nZeilen", "a\r\nb", "日本語 👩‍👩‍👧 café", "10 €"] { #expect(RiskRules.isPlainText(t), "\(t.debugDescription)") }
        for t in ["ls\u{4}", "a\tb", "\u{1B}[A", "x\u{3}", "x\u{F}", "\u{F728}", "a\u{7F}"] { #expect(!RiskRules.isPlainText(t), "\(t.debugDescription)") }
    }

    @Test func privateApps() {
        for id in ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.Passwords", "com.apple.systempreferences"] { #expect(PrivateApps.never(id), "\(id)") }
        for id in ["dev.warp.Warp-Stable", "com.googlecode.iterm2", "com.apple.Terminal", "com.apple.ScriptEditor2", "com.microsoft.teams2", "net.whatsapp.WhatsApp", "com.apple.Notes"] { #expect(PrivateApps.onlyByHand(id), "\(id)") }
        for id in ["com.apple.calculator", "com.apple.TextEdit", "app.example.maker", "com.linear"] { #expect(!PrivateApps.never(id) && !PrivateApps.onlyByHand(id), "\(id)") }
        #expect(PrivateApps.runsCommands("dev.warp.Warp-Stable"))
    }
}

@Suite struct WildLooks {
    /// Code that lies about how much it drew, or draws with wild numbers, must neither crash nor hang.
    @Test(arguments: ["N = 5000000", "OPS = new Uint8Array(4); N = 3000", "OPS = 'x'; N = 9", "OPS[0] = 19; OPS[1] = 1e300; OPS[2] = 27; OPS[3] = 1e18; OPS[4] = 37; OPS[5] = NaN; OPS[11] = 9e99; N = 20",
                      "OPS[0] = 9; N = 1", "c.symbol('star', 0, 0, 20, 1e20)", "c.symbol('star', 0, 0, 1e20, 400)", "c.setLineDash(Array(5000).fill(3)); c.stroke()", "c.lineWidth = Infinity; c.arc(NaN, 0, -5, 0, 1e30); c.fill()"])
    func areTamed(_ code: String) throws {
        let p = try LookProgram(Look(id: "w", name: "Wild", why: [], code: "({ pointer(c, s) { \(code) } })"))
        _ = p.check()
        let d = p.run("pointer", LookProgram.pointerValues(time: 0, press: 0, lean: 0, height: 0, wave: 1, size: 1, alone: true))
        #expect(d.ops.count <= 120_000)
        let c = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        Painter().paint(d, in: c, scale: 1)
    }
}

@Suite struct Sockets {
    /// An agent that stops reading must not hold up the one who sends, and closing must work at once.
    @MainActor @Test func aSilentAgentHoldsNobodyUp() async throws {
        let path = NSTemporaryDirectory() + "m\(Int.random(in: 1000...9999))/s.sock", listener = SocketListener()
        defer { listener.stop(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let (got, tell) = AsyncStream<SocketConnection>.makeStream()
        try listener.start(path: path) { c in tell.yield(c); c.readLines { _ in } }
        let silent = try SocketConnection.connect(path: path)
        var it = got.makeAsyncIterator()
        let server = await it.next()!, big = String(repeating: "x", count: 3_000_000), start = Date()
        for _ in 0..<4 { server.send(big) }
        #expect(Date().timeIntervalSince(start) < 0.5)
        server.close()
        #expect(Date().timeIntervalSince(start) < 1)
        silent.close()
    }

    @Test func everythingSentArrivesBeforeTheEnd() async throws {
        let path = NSTemporaryDirectory() + "m\(Int.random(in: 1000...9999))/s.sock", listener = SocketListener()
        defer { listener.stop(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let (lines, tell) = AsyncStream<Int>.makeStream()
        try listener.start(path: path) { c in c.readLines { tell.yield($0.count) }; tell.finish() }
        let c = try SocketConnection.connect(path: path)
        for n in 1...50 { c.send(String(repeating: "a", count: n * 1000)) }
        c.flush(); c.close()
        var all: [Int] = []
        for await n in lines { all.append(n) }
        #expect(all == (1...50).map { $0 * 1000 })
    }
}
