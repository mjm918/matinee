import AppKit

/// Apps that hold private things, and apps in which typed words become commands for this Mac.
public enum PrivateApps {
    /// Passwords and this Mac's own settings. Never filmed, whoever asks.
    static let shut = ["com.apple.passwords", "com.apple.keychainaccess", "com.apple.systempreferences", "com.apple.migrateassistant", "com.apple.diskutility", "com.apple.finder",
                       "com.1password", "com.agilebits.onepassword", "com.bitwarden", "com.dashlane", "com.lastpass", "org.keepassxc", "org.keepassx", "me.proton.pass", "com.nordpass", "in.sinew.enpass", "com.callpod.keeper", "com.roboform",
                       "com.apple.authenticator", "com.authy"]
    /// Terminals and script tools.
    static let shells = ["com.apple.terminal", "com.googlecode.iterm2", "dev.warp", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby", "dev.commandline.wave",
                         "com.apple.scripteditor", "com.apple.automator", "com.apple.shortcuts", "com.apple.activitymonitor", "com.apple.console", "com.raycast", "com.runningwithcrayons.alfred"]
    /// Other people's words.
    static let talk = ["com.apple.mobilesms", "com.apple.mail", "com.apple.facetime", "com.apple.mobilephone", "com.apple.addressbook", "com.microsoft.outlook", "com.microsoft.teams", "com.readdle.smartemail", "com.superhuman", "com.mimestream", "org.mozilla.thunderbird", "it.bloop.airmail",
                       "net.whatsapp", "desktop.whatsapp", "org.whispersystems", "ru.keepcoder.telegram", "com.tdesktop.telegram", "org.telegram", "com.hnc.discord", "com.tinyspeck.slackmacgap", "com.facebook.archon", "com.tencent.xinwechat", "jp.naver.line", "com.viber", "us.zoom", "com.skype", "im.riot", "com.beeper", "com.larksuite", "com.electron.lark",
                       "com.apple.photos", "com.apple.notes", "com.apple.ical", "com.apple.reminders", "com.apple.journal", "com.apple.health"]

    private static func has(_ list: [String], _ id: String) -> Bool { let i = id.lowercased(); return list.contains { i == $0 || i.hasPrefix($0 + ".") || i.hasPrefix($0 + "-") || (i.hasPrefix($0) && i.dropFirst($0.count).allSatisfy(\.isNumber)) } }

    public static func never(_ id: String) -> Bool { has(shut, id) }
    /// Only when the user picks it themself, never because an agent named it.
    public static func onlyByHand(_ id: String) -> Bool { has(shells, id) || has(talk, id) }
    /// Enter runs what was typed.
    public static func runsCommands(_ id: String) -> Bool { has(shells, id) }

    public static func isBrowser(_ app: URL) -> Bool {
        guard let page = URL(string: "https://example.com") else { return false }
        return NSWorkspace.shared.urlsForApplications(toOpen: page).contains { $0.standardizedFileURL.path == app.standardizedFileURL.path }
    }
}
