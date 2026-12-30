import Foundation
import Testing
@testable import MatineeCore

@Suite struct UpdateTests {
    @Test func comparesVersions() {
        #expect(ReleaseInfo.isNewer("0.2.0", than: "0.1.0"))
        #expect(ReleaseInfo.isNewer("0.10.0", than: "0.9.9"))
        #expect(ReleaseInfo.isNewer("1.0", than: "0.99.99"))
        #expect(!ReleaseInfo.isNewer("0.1.0", than: "0.1.0"))
        #expect(!ReleaseInfo.isNewer("0.1.0", than: "0.1"))
        #expect(!ReleaseInfo.isNewer("0.0.9", than: "0.1.0"))
        for odd in ["banana", "", "1..2", "1.-2", "1.2.3.4.5", "1.2.3-beta", "1.99999999999999999999"] { #expect(!ReleaseInfo.isNewer(odd, than: "0.1.0"), "\(odd)") }
    }

    private func answer(_ more: String) -> Data { Data(#"{"tag_name":"v0.2.0","body":"New things\n",\#(more)}"#.utf8) }
    private func file(_ name: String, _ place: String) -> String { #"{"name":"\#(name)","browser_download_url":"\#(place)/\#(name)"}"# }

    @Test func readsARelease() throws {
        let at = "https://github.com/mjm918/matinee-releases/releases/download/v0.2.0"
        let info = try ReleaseInfo.parse(answer(#""draft":false,"assets":[\#(file("SHA256SUMS", at)),\#(file("Matinee-0.2.0.dmg", at)),\#(file("Matinee-0.2.0.zip", at))]"#))
        #expect(info.version == "0.2.0")
        #expect(info.notes == "New things")
        #expect(info.zip?.absoluteString == at + "/Matinee-0.2.0.zip")
    }

    @Test func refusesWhatIsNotARelease() throws {
        #expect(throws: UpdateError.self) { try ReleaseInfo.parse(answer(#""draft":true"#)) }
        #expect(throws: UpdateError.self) { try ReleaseInfo.parse(answer(#""prerelease":true"#)) }
        #expect(throws: UpdateError.self) { try ReleaseInfo.parse(Data("<html>".utf8)) }
        #expect(throws: UpdateError.self) { try ReleaseInfo.parse(Data(#"{"tag_name":"latest"}"#.utf8)) }
    }

    @Test func takesOnlyItsOwnFileOverASafeLine() throws {
        #expect(try ReleaseInfo.parse(answer(#""assets":[\#(file("Matinee-0.2.0.zip", "http://example.com"))]"#)).zip == nil)
        #expect(try ReleaseInfo.parse(answer(#""assets":[\#(file("Matinee-0.1.0.zip", "https://example.com"))]"#)).zip == nil)
        #expect(try ReleaseInfo.parse(answer(#""assets":[\#(file("Matinee-0.2.0.zip", "http://127.0.0.1:8000"))]"#)).zip != nil)
    }
}
