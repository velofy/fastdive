import CryptoKit
@testable import FastdiveKit
import Foundation
import Testing

/// Calls that Fastdive starts itself.
@MainActor
struct RingTests {
    private func settings(_ url: String) -> String { "# Fastdive\nAGENT_NAME=fastdive-abc123\nLIVEKIT_URL=\"\(url)\"\nLIVEKIT_API_KEY=key\nLIVEKIT_API_SECRET='se=cret'\n" }

    private func claims(_ token: String) throws -> JSON {
        let parts = token.split(separator: ".").map(String.init)
        let plain = { (s: String) in Data(base64Encoded: s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").padding(toLength: (s.count + 3) / 4 * 4, withPad: "=", startingAt: 0)) }
        let seal = try #require(plain(parts[2]))
        #expect(HMAC<SHA256>.isValidAuthenticationCode(seal, authenticating: Data("\(parts[0]).\(parts[1])".utf8), using: SymmetricKey(data: Data("se=cret".utf8))))
        let body = try #require(plain(parts[1]))
        return try #require(JSON(body))
    }

    @Test func thePassIsForOneRoomAndNotForLong() throws {
        let kit = try #require(LiveKit(settings: settings("wss://x.livekit.cloud")))
        #expect(kit.address == "wss://x.livekit.cloud")
        let pass = try claims(kit.pass(to: "room-1"))
        let may = pass["video"]
        #expect(may["room"].string == "room-1" && may["roomJoin"].bool == true && may["canPublish"].bool == true && may["canSubscribe"].bool == true)
        #expect(may["roomAdmin"].bool == nil && may["roomCreate"].bool == nil)
        #expect(pass["sub"].string == "chert-room-1" && pass["iss"].string == "key")
        let from = try #require(pass["nbf"].int), to = try #require(pass["exp"].int), now = Int(Date().timeIntervalSince1970)
        #expect(to - from <= 7200 && to - now > 90 && from <= now)
    }

    @Test(arguments: ["http://x.livekit.cloud", "ws://x.livekit.cloud", "wss://me:pw@x.livekit.cloud", "", "x"])
    func onlyASafeAddress(_ url: String) { #expect(LiveKit(settings: settings(url)) == nil) }

    @Test func aFileWithoutAllKeysIsNone() { #expect(LiveKit(settings: "LIVEKIT_URL=wss://x.livekit.cloud\nAGENT_NAME=a\nLIVEKIT_API_KEY=\nLIVEKIT_API_SECRET=s") == nil) }

    @Test func theHelperComesIn() async throws {
        let mock = try await Mock([.head(200), .send("{}")], [.head(200), .send(#"{"participants":[{"identity":"agent-7","tracks":[]}]}"#)],
                                  [.head(200), .send(#"{"participants":[{"identity":"agent-7","tracks":[{"sid":"T"}]}]}"#)], [.head(200), .send("{}")])
        let kit = try #require(LiveKit(settings: settings(mock.url.absoluteString.replacingOccurrences(of: "http", with: "ws"))))
        #expect(await kit.open("room-1") == "agent-7")
        await kit.close("room-1")
        #expect(mock.requests.map(\.line).map { $0.split(separator: " ")[1] } == ["/twirp/livekit.AgentDispatchService/CreateDispatch", "/twirp/livekit.RoomService/ListParticipants", "/twirp/livekit.RoomService/ListParticipants", "/twirp/livekit.RoomService/DeleteRoom"])
        #expect(mock.requests[0].body["agent_name"].string == "fastdive-abc123" && mock.requests[0].body["room"].string == "room-1")
        let token = try #require(mock.requests[0].headers["authorization"]?.dropFirst(7))
        #expect(try claims(String(token))["video"]["roomAdmin"].bool == true)
    }

    @Test func nobodyComesIn() async throws {
        let mock = try await Mock([.head(401), .send("{}")])
        let kit = try #require(LiveKit(settings: settings(mock.url.absoluteString.replacingOccurrences(of: "http", with: "ws"))))
        #expect(await kit.open("room-1") == nil)
        #expect(mock.requests.count == 1)
    }

    @Test func aCallIsOneCall() async throws {
        let ok = #"{"data":{"id":"C1","status":"allocating"},"request_id":"r"}"#
        let mock = try await Mock([.head(503), .send("{}")], [.head(201), .send(ok)], [.head(202), .send("{}")])
        let chert = Chert(project: "p", key: "ftk_x", base: mock.url)
        #expect(await chert.call("+14155550132", on: "L", id: "fastdive-room-1", at: "wss://x.livekit.cloud", pass: "jwt", helper: "agent-7") == .success("C1"))
        #expect(mock.requests.count == 2 && Set(mock.requests.map { $0.headers["idempotency-key"] }) == ["fastdive-room-1"])
        let body = mock.requests[1].body
        #expect(body["direction"].string == "outbound" && body["mode"].string == "customer_managed" && body["destination_type"].string == "phone" && body["media"]["audio"].bool == true && body["media"]["video"].bool == false)
        #expect(body["livekit_url"].string == "wss://x.livekit.cloud" && body["participant_token"].string == "jwt" && body["remote_participant_identity"].string == "agent-7")
        mock.page("/calls/C1/events", #"{"data":{"call_id":"C1","events":[{"type":"active"}]}}"#)
        mock.page("/calls/C1", #"{"data":{"id":"C1","status":"active","terminal_reason":null}}"#)
        // Active is not enough: nobody may have picked up.
        #expect(await chert.stage(of: "C1") == .rings)
        mock.page("/calls/C1/events", #"{"data":{"call_id":"C1","events":[{"type":"active"},{"type":"bridge_ready"}]}}"#)
        #expect(await chert.stage(of: "C1") == .taken)
        mock.page("/calls/C1", #"{"data":{"id":"C1","status":"ended","terminal_reason":"declined"}}"#)
        #expect(await chert.stage(of: "C1") == .over)
        await chert.end("C1")
        #expect(mock.requests.last?.line.contains("/api/v1/calls/C1/end ") == true)
    }

    @Test func aKeyThatMayNotCallSaysSo() async throws {
        let mock = try await Mock([.head(403), .send(#"{"error":{"code":"forbidden","message":"No."}}"#)])
        let chert = Chert(project: "p", key: "ftk_x", base: mock.url)
        guard case .failure(let why) = await chert.call("+14155550132", on: "L", id: "fastdive-room-1", at: "wss://x", pass: "jwt", helper: "a") else { return #expect(Bool(false)) }
        #expect(why.words.contains("facetime:write") && mock.requests.count == 1)
    }
}
