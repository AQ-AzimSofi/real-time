import Foundation
import Testing
@testable import RealtimeHUD

struct EnvFileTests {
    private func value(_ name: String, in contents: String) throws -> String? {
        let url = try TestSupport.temporaryDirectory().appendingPathComponent(".env")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return EnvFile.value(name, in: url)
    }

    @Test func readsPlainValue() throws {
        #expect(try value("GEMINI_API_KEY", in: "GEMINI_API_KEY=abc123\n") == "abc123")
    }

    @Test func stripsDoubleAndSingleQuotes() throws {
        #expect(try value("K", in: "K=\"abc\"") == "abc")
        #expect(try value("K", in: "K='abc'") == "abc")
    }

    @Test func acceptsExportPrefix() throws {
        #expect(try value("K", in: "export K=abc") == "abc")
    }

    @Test func missingKeyReturnsNil() throws {
        #expect(try value("K", in: "OTHER=1\n") == nil)
    }

    @Test func emptyValueReturnsNil() throws {
        #expect(try value("K", in: "K=\n") == nil)
        #expect(try value("K", in: "K=\"\"\n") == nil)
    }

    @Test func missingFileReturnsNil() {
        #expect(EnvFile.value("K", in: URL(fileURLWithPath: "/nonexistent/.env")) == nil)
    }

    @Test func picksTheRequestedKeyAmongSeveral() throws {
        #expect(try value("B", in: "A=1\nB=2\nC=3\n") == "2")
    }

    @Test func doesNotMatchKeysThatOnlyShareAPrefix() throws {
        #expect(try value("KEY", in: "KEY_2=x\n") == nil)
    }

    @Test func keepsEqualsSignsInsideTheValue() throws {
        #expect(try value("K", in: "K=a=b==\n") == "a=b==")
    }

    @Test func toleratesSurroundingWhitespace() throws {
        #expect(try value("K", in: "  K= abc  \n") == "abc")
    }
}
