import Foundation

/// What the app knows about an element before an agent acts on it.
public struct ElementFacts: Equatable, Sendable {
    public var role: String
    public var name: String
    public var tag: String
    /// The `type` of an input or button.
    public var type: String
    public var autocomplete: String
    public var href: String
    /// Text on the button that would send the form this element sits in.
    public var formSubmitName: String
    public var formHasPassword: Bool
    public var formHasPayment: Bool
    public var formIsSearch: Bool
    /// True when a click on this element sends its form.
    public var submitsForm: Bool
    /// The page says text can be put in it.
    public var editable: Bool
    /// What else a field says about itself: its name, id, placeholder and label.
    public var hint: String
    /// Names of buttons right beside a field that sits in no form. Chats are built like that.
    public var beside: String
    /// The page is in a language these rules do not know.
    public var foreign: Bool

    public init(role: String = "", name: String = "", tag: String = "", type: String = "", autocomplete: String = "",
                href: String = "", formSubmitName: String = "", formHasPassword: Bool = false,
                formHasPayment: Bool = false, formIsSearch: Bool = false, submitsForm: Bool = false, editable: Bool = false, hint: String = "", beside: String = "", foreign: Bool = false) {
        self.role = role; self.name = name; self.tag = tag; self.type = type; self.autocomplete = autocomplete
        self.href = href; self.formSubmitName = formSubmitName; self.formHasPassword = formHasPassword
        self.formHasPayment = formHasPayment; self.formIsSearch = formIsSearch; self.submitsForm = submitsForm
        self.editable = editable; self.hint = hint; self.beside = beside; self.foreign = foreign
    }

    public init(json: JSONValue) {
        self.init(role: json["role"]?.stringValue ?? "", name: json["name"]?.stringValue ?? "",
                  tag: json["tag"]?.stringValue ?? "", type: json["type"]?.stringValue ?? "",
                  autocomplete: json["autocomplete"]?.stringValue ?? "", href: json["href"]?.stringValue ?? "",
                  formSubmitName: json["formSubmitName"]?.stringValue ?? "",
                  formHasPassword: json["formHasPassword"]?.boolValue ?? false,
                  formHasPayment: json["formHasPayment"]?.boolValue ?? false,
                  formIsSearch: json["formIsSearch"]?.boolValue ?? false,
                  submitsForm: json["submitsForm"]?.boolValue ?? false,
                  editable: json["editable"]?.boolValue ?? false, hint: json["hint"]?.stringValue ?? "",
                  beside: json["beside"]?.stringValue ?? "", foreign: json["foreign"]?.boolValue ?? false)
    }

    /// Words can be typed into it. To type into a thing it is clicked first, so what is no field is never typed into:
    /// that click would press it.
    public var takesText: Bool {
        switch tag {
        case "input": !["button", "submit", "reset", "image", "checkbox", "radio", "file", "range", "color", "hidden"].contains(type.lowercased())
        case "textarea": true
        case "button", "select", "a", "summary", "label", "option": false
        // Whatever lies in an editable part counts as editable too, a button in there as well.
        default: editable && ["", "textbox", "searchbox", "combobox"].contains(role.lowercased())
        }
    }

    /// Something inside an editable part, not that part itself. It may be a button that does not say so.
    var isInsideEditable: Bool { takesText && role.isEmpty && !["input", "textarea"].contains(tag) }

    /// Enter or space on it is a click on it.
    /// Any part of a page can be made into a button, so everything that has the keyboard and is no text field counts.
    var isPressedByKeys: Bool { !takesText && !showsAnotherPage && !["select", "body", "html", ""].contains(tag) }

    /// It can show a page of another site, which Matinee cannot look into.
    public var showsAnotherPage: Bool { ["iframe", "frame", "object", "embed"].contains(tag) }

    /// What names of secret fields look like. The page script uses the same words, so there it is written for both.
    public static let secretWords = #"pass-?_?\s?(word|code|phrase|wd)|passwort|mot de passe|contrase|\bsenha|kata laluan|kata sandi|card.?(number|num|no\b)|cc-?_?(num|number|exp|name|csc)|kartennummer|num[eé]ro de carte|\bcv[cv]2?\b|\bcsc\b|security code|\botp\b|one.?time.?(code|pass)|verification.?code|\b2fa\b|\bmfa\b|\btotp\b|\bpin.?(code|number)\b|\biban\b|account.?number|routing.?number|sort.?code|\bssn\b|social security|api.?key|secret.?key|access.?token"#

    /// Password, one-time code and card fields. Agents never type into these and never read them.
    public var isSecretField: Bool {
        let t = type.lowercased(), ac = autocomplete.lowercased()
        if t == "password" { return true }
        if ac.contains("password") || ac.contains("one-time-code") || ac.hasPrefix("cc-") { return true }
        return takesText && (hint + " " + name).range(of: Self.secretWords, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

public enum AgentAction: Equatable, Sendable {
    case click
    case type(submit: Bool)
    case pressEnter
    case pressSpace
    case select
}

public enum Risk: Equatable, Sendable {
    case none
    /// The step waits for the user. The text says why, in plain words.
    case needsUser(String)
    /// The step is never done by an agent. The user does it.
    case userOnly(String)
}

/// Decides which steps an agent may take alone and which wait for the user.
/// This runs in the app, outside the model, so a page cannot talk its way past it.
public enum RiskRules {
    // English first, then German, French, Spanish, Portuguese, Italian, Dutch, Malay and Indonesian. Written without accents.
    static let money = ["buy", "purchase", "pay", "checkout", "check out", "place order", "order now", "complete order", "rent", "hire",
                        "subscribe", "donate", "bid", "transfer", "withdraw", "send money", "confirm and pay", "upgrade", "book now", "reserve", "start trial", "start free trial",
                        "kaufen", "jetzt kaufen", "bezahlen", "zahlen", "bestellen", "zahlungspflichtig bestellen", "abonnieren", "spenden", "uberweisen", "buchen", "zur kasse",
                        "acheter", "payer", "commander", "s abonner", "reserver", "faire un don", "passer la commande",
                        "comprar", "pagar", "pedir", "suscribirse", "suscribirme", "reservar", "donar", "finalizar compra", "assinar", "doar",
                        "acquista", "compra", "paga", "ordina", "abbonati", "prenota", "dona",
                        "kopen", "betalen", "afrekenen", "bestel", "abonneren", "doneren",
                        "beli", "bayar", "pesan", "langgan", "langganan", "derma", "tempah"]
    static let publish = ["send", "post", "publish", "tweet", "share", "reply", "comment", "submit", "apply", "invite", "email", "follow", "merge", "deploy", "vote", "repost",
                          "senden", "absenden", "abschicken", "veroffentlichen", "teilen", "antworten", "kommentieren", "einladen", "posten",
                          "envoyer", "publier", "partager", "repondre", "commenter", "inviter",
                          "enviar", "publicar", "compartir", "responder", "comentar", "invitar", "compartilhar", "convidar",
                          "invia", "pubblica", "condividi", "rispondi", "commenta", "invita",
                          "verzenden", "versturen", "plaatsen", "delen", "beantwoorden", "uitnodigen",
                          "hantar", "kirim", "kongsi", "bagikan", "balas", "terbitkan", "jemput", "undang"]
    static let destroy = ["delete", "remove", "erase", "discard", "cancel subscription", "close account", "trash", "archive", "uninstall", "empty trash",
                          "deactivate", "unsubscribe", "unfollow", "reset", "revoke", "sign out", "log out", "logout", "quit", "shut down",
                          "loschen", "entfernen", "verwerfen", "kundigen", "zurucksetzen", "abmelden", "konto loschen", "in den papierkorb", "deinstallieren", "leeren",
                          "supprimer", "effacer", "enlever", "retirer", "resilier", "reinitialiser", "se deconnecter", "deconnexion", "corbeille", "vider",
                          "eliminar", "borrar", "quitar", "descartar", "cerrar sesion", "restablecer", "excluir", "apagar", "remover", "sair", "papelera", "vaciar",
                          "elimina", "cancella", "rimuovi", "svuota", "esci", "disconnetti",
                          "verwijderen", "wissen", "uitloggen", "opzeggen", "legen",
                          "padam", "buang", "hapus", "keluar", "kosongkan"]
    static let account = ["sign up", "create account", "register", "authorize", "authorise", "allow", "grant", "accept",
                          "agree", "confirm", "install", "connect", "save changes", "change password",
                          "registrieren", "konto erstellen", "zulassen", "erlauben", "akzeptieren", "zustimmen", "bestatigen", "installieren", "verbinden",
                          "s inscrire", "creer un compte", "autoriser", "accepter", "confirmer", "installer", "connecter",
                          "registrarse", "crear cuenta", "autorizar", "permitir", "aceptar", "confirmar", "instalar", "conectar", "criar conta", "aceitar",
                          "registrati", "crea account", "autorizza", "consenti", "accetta", "conferma", "installa", "collega",
                          "registreren", "account aanmaken", "toestaan", "accepteren", "bevestigen", "installeren", "koppelen",
                          "daftar", "cipta akaun", "buat akun", "benarkan", "izinkan", "setuju", "sahkan", "pasang"]
    /// Written without spaces between words, so they are looked for anywhere.
    static let moneySigns = ["购买", "購買", "支付", "付款", "下单", "结账", "結帳", "订阅", "訂閱", "購入", "注文", "支払", "구매", "결제", "купить", "оплатить", "заказать", "شراء", "ادفع"]
    static let destroySigns = ["删除", "刪除", "移除", "清空", "注销", "登出", "削除", "消去", "ログアウト", "삭제", "로그아웃", "удалить", "выйти", "حذف"]
    static let publishSigns = ["发送", "發送", "发布", "發佈", "分享", "提交", "评论", "送信", "投稿", "共有", "보내기", "게시", "공유", "отправить", "опубликовать", "поделиться", "إرسال", "نشر"]
    static let accountSigns = ["注册", "註冊", "同意", "授权", "確認", "确认", "允许", "登録", "許可", "가입", "동의", "허용", "зарегистрироваться", "разрешить", "подтвердить", "موافق", "تسجيل"]

    static func plain(_ text: String) -> String {
        " " + text.replacingOccurrences(of: "ß", with: "ss").folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US")).lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression) + " "
    }

    static func matches(_ text: String, _ words: [String]) -> String? {
        let t = plain(text)
        return words.first { t.contains(" " + $0 + " ") }
    }

    /// "Clear" is what a button does, or how glass looks. In a short name it always counts as doing. In a long description it counts
    /// when it comes first or last, or when something is named that can be emptied.
    static func clears(_ label: String) -> Bool {
        let words = plain(label).split(separator: " ").map(String.init)
        for (i, w) in words.enumerated() where w == "clear" {
            if words.count < 6 || i == 0 || i == words.count - 1 || emptied.contains(words[i + 1]) || ["and", "or", "to", "then", "will"].contains(words[i - 1]) { return true }
        }
        return false
    }
    private static let emptied: Set<String> = ["all", "everything", "it", "them", "this", "these", "that", "the", "my", "your", "any", "every", "history", "data", "cache", "cookies", "list", "chat", "chats", "cart", "basket", "messages", "conversation",
                                               "recent", "recents", "items", "downloads", "log", "logs", "notifications", "canvas", "board", "page", "form", "selection", "completed", "done", "queue", "playlist", "storage", "tasks", "notes", "files", "photos", "contacts", "records", "and"]

    private static func shows(_ text: String, _ signs: [String]) -> Bool { let t = text.lowercased(); return signs.contains { t.contains($0) } }

    static func reason(for label: String) -> String? {
        if matches(label, money) != nil || shows(label, moneySigns) { return "This may spend money." }
        if matches(label, destroy) != nil || clears(label) || shows(label, destroySigns) { return "This may delete or undo something." }
        if matches(label, publish) != nil || shows(label, publishSigns) { return "This sends or posts something others can see." }
        if matches(label, account) != nil || shows(label, accountSigns) { return "This changes an account or gives a permission." }
        return nil
    }

    /// For Enter beside a row of buttons: only sending and paying count. A "Clear" next to a field does not make Enter clear it.
    public static func sends(_ labels: String) -> String? {
        if matches(labels, money) != nil || shows(labels, moneySigns) { return "This may spend money." }
        if matches(labels, publish.filter { !["follow", "email", "comment", "share", "vote"].contains($0) }) != nil || shows(labels, publishSigns) { return "This sends or posts something others can see." }
        return nil
    }

    /// The names of the buttons that lie right beside a text field, for apps that say nothing about what belongs together.
    /// A field for searching is a row with suggestions under it: their long names are places to go to, not buttons that send.
    public static func beside(_ field: Box, named name: String, buttons: [(name: String, box: Box)]) -> String {
        let looks = plain(name), search = ["search", "find", "go to", "address", "suche", "suchen", "rechercher", "chercher", "buscar", "cerca", "zoeken", "cari"].contains { looks.contains(" " + $0 + " ") }
        return buttons.filter { b in
            let dx = max(b.box.x - field.x - field.w, field.x - b.box.x - b.box.w, 0), dy = max(b.box.y - field.y - field.h, field.y - b.box.y - b.box.h, 0)
            return dx <= 90 && dy <= 50 && (!search || plain(b.name).split(separator: " ").count <= 2)
        }.map(\.name).prefix(12).joined(separator: " | ")
    }

    /// Whether a key does what Enter does. Control with M, J, O or C is Enter too, in terminals and in every text field of the Mac.
    public static func isEnter(_ key: String, control: Bool) -> Bool {
        key == "\r" || key == "\n" || key == "\u{3}" || (control && ["m", "j", "o", "c"].contains(key.lowercased()))
    }

    /// Letters a person types. Keys in disguise (Control-D, Escape, Tab, arrows) are none: they would get past the rules for keys.
    /// A new line is fine, it is judged as Enter.
    public static func isPlainText(_ text: String) -> Bool {
        text.allSatisfy { c in c.isNewline || c.unicodeScalars.allSatisfy { $0.properties.generalCategory != .control && !(0xF700...0xF8FF).contains($0.value) } }
    }

    static let running = ["run", "execute", "play", "start", "launch", "paste", "step", "resume", "ausfuhren", "starten", "einsetzen", "executer", "lancer", "coller", "ejecutar", "pegar", "executar", "colar", "esegui", "incolla", "uitvoeren", "plakken", "jalankan", "tampal", "tempel"]

    /// Terminals and script tools: a button or menu that runs what was written there, or puts in what was copied somewhere else.
    public static func runs(_ label: String) -> Bool { matches(label, running) != nil }

    /// The same for keys. With Control only what moves in the line or clears the screen is let through: the rest can run, stop or end something.
    public static func runs(key: String, control: Bool, command: Bool) -> Bool {
        if isEnter(key, control: control) { return true }
        if control { return !["a", "e", "f", "b", "l", "u", "k"].contains(key.lowercased()) }
        return command && ["v", "r"].contains(key.lowercased())
    }

    /// The name of a menu item that has a key of its own.
    public static func menu(_ name: String) -> Risk { reason(for: name).map { .needsUser($0) } ?? .none }

    public static func assess(_ action: AgentAction, on element: ElementFacts) -> Risk {
        if element.isSecretField {
            switch action {
            case .type, .pressEnter, .pressSpace: return .userOnly("Passwords, codes and card numbers are typed by you, not by an agent.")
            case .click, .select: break
            }
        }
        let label = element.name
        if action == .pressEnter || action == .pressSpace {
            if element.isPressedByKeys { return assess(.click, on: element) }
            if element.showsAnotherPage {
                return .needsUser("This part of the page is from another site. Matinee cannot see what the key does there.")
            }
        }
        // To type into a thing it is clicked first, and Enter or Space may press it.
        if action != .click, action != .select, element.isInsideEditable {
            let press = assess(.click, on: element)
            if press != .none { return press }
        }
        switch action {
        case .click:
            if element.submitsForm {
                if element.formHasPassword { return .needsUser("This sends a sign-in form.") }
                if element.formHasPayment { return .needsUser("This sends payment details.") }
                if element.formIsSearch, reason(for: label) == nil || matches(label, ["search", "find", "go"]) != nil { return .none }
                if element.foreign, reason(for: label) == nil { return .needsUser("This sends a form, in a language Matinee does not know.") }
            }
            if let why = reason(for: label) {
                // A search box's "Submit" is not risky.
                if element.formIsSearch, matches(label, publish) != nil, matches(label, money + destroy + account) == nil, !clears(label) { return .none }
                return .needsUser(why)
            }
            return .none

        case .pressEnter, .type(submit: true):
            // Enter in a form field sends the form: judge it like the form's own button.
            if element.formHasPassword { return .needsUser("This sends a sign-in form.") }
            if element.formHasPayment { return .needsUser("This sends payment details.") }
            if element.formIsSearch { return .none }
            if !element.formSubmitName.isEmpty, let why = reason(for: element.formSubmitName) { return .needsUser(why) }
            if !element.formSubmitName.isEmpty, element.foreign { return .needsUser("This sends a form, in a language Matinee does not know.") }
            if let why = sends(element.beside) { return .needsUser(why) }
            return .none

        case .type(submit: false), .select, .pressSpace:
            return .none
        }
    }
}

// MARK: - "Are you human?" checks

public struct PageFacts: Equatable, Sendable {
    public var title: String
    public var bodyText: String
    /// Addresses of frames on the page that are big enough to be seen.
    public var visibleFrames: [String]
    /// True when the page has one of the known check widgets on it (by its markup).
    public var hasCheckWidget: Bool

    public init(title: String = "", bodyText: String = "", visibleFrames: [String] = [], hasCheckWidget: Bool = false) {
        self.title = title; self.bodyText = bodyText; self.visibleFrames = visibleFrames; self.hasCheckWidget = hasCheckWidget
    }
}

public enum BotCheck: Equatable, Sendable {
    case none
    /// The whole page is a check. Nothing else can be done until it is passed.
    case wall(String)
    /// The page works, but a check sits in it (often next to a form button).
    case widget(String)

    public var isPresent: Bool { self != .none }
}

/// Spots pages that ask the visitor to prove they are a person.
/// Matinee does not answer these. It pauses the agent and hands the page to the user.
public enum BotCheckDetector {
    static let wallTitles = ["just a moment", "attention required", "verify you are human", "are you a robot",
                             "security check", "pardon our interruption", "human verification", "access denied",
                             "robot check", "bot verification", "checking your browser", "one more step", "please verify"]
    static let wallPhrases = ["verify you are human", "verifying you are human", "checking if the site connection is secure",
                              "confirm you are not a robot", "confirm you're not a robot", "are you a robot",
                              "unusual traffic", "press and hold", "press & hold", "complete the security check",
                              "enable javascript and cookies to continue", "prove you are human", "automated access"]
    static let frameHosts: [(String, String)] = [
        ("challenges.cloudflare.com", "Cloudflare"), ("hcaptcha.com", "hCaptcha"), ("google.com/recaptcha", "reCAPTCHA"),
        ("recaptcha.net", "reCAPTCHA"), ("arkoselabs.com", "Arkose"), ("funcaptcha.com", "Arkose"),
        ("captcha-delivery.com", "DataDome"), ("perimeterx", "PerimeterX"), ("px-cdn.net", "PerimeterX"),
    ]

    public static func detect(_ page: PageFacts) -> BotCheck {
        let title = page.title.lowercased()
        let body = page.bodyText.lowercased()
        let short = page.bodyText.count < 1500
        let frameVendor = page.visibleFrames.lazy.compactMap { src -> String? in
            let s = src.lowercased()
            return frameHosts.first { s.contains($0.0) }?.1
        }.first

        if short, wallTitles.contains(where: { title.contains($0) }) {
            return .wall(frameVendor ?? "this site")
        }
        if short, wallPhrases.contains(where: { body.contains($0) }) {
            return .wall(frameVendor ?? "this site")
        }
        if let frameVendor { return short ? .wall(frameVendor) : .widget(frameVendor) }
        if page.hasCheckWidget { return .widget("this site") }
        return .none
    }
}
