import WebRTC
import XCTest

@testable import VillageLens

final class LiveCameraTests: XCTestCase {
    func testMediaStartsOnceBeforeOptionalGuideAcknowledgement() {
        var startup = LiveStartup()
        let confirmation = LiveCameraEvent(
            type: "session.instructions.appended", delta: nil, startMs: nil, endMs: nil,
            clientEventId: LiveShoppingLinkTool.instructionsID)
        XCTAssertFalse(startup.confirmsGuide(confirmation))
        XCTAssertTrue(startup.beginMedia())
        XCTAssertFalse(startup.beginMedia())
        XCTAssertTrue(startup.confirmsGuide(confirmation))
        XCTAssertFalse(startup.beginMedia())
    }

    func testBookLinkUsesOnlyTheFixedAmazonSearchDestination() throws {
        let link = try XCTUnwrap(LiveShoppingLink(marketplace: .amazon, title: "  C++ & Books? ", author: "Ada Writer"))
        let parts = try XCTUnwrap(URLComponents(url: link.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "https")
        XCTAssertEqual(parts.host, "www.amazon.com")
        XCTAssertEqual(parts.path, "/s")
        XCTAssertEqual(
            parts.queryItems,
            [
                URLQueryItem(name: "k", value: "C++ & Books? Ada Writer")
            ])
        XCTAssertTrue(link.url.absoluteString.contains("C%2B%2B"))
        XCTAssertNil(LiveShoppingLink(marketplace: .amazon, title: " ", author: nil))
    }

    func testBookToolHandlesCompletedCallsAndKeepsTheURLOutOfTheVoiceResult() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let event = try decoder.decode(
            LiveCameraEvent.self,
            from: Data(
                #"""
                    {"type":"response.event","event":{
                      "type":"response.output_item.done","item":{
                        "type":"function_call","name":"show_shopping_link","call_id":"call_123",
                        "arguments":"{\"marketplace\":\"etsy\",\"title\":\"Charlotte's Web\",\"author\":\"E. B. White\"}"
                      }}}
                """#.utf8))

        let result = try XCTUnwrap(LiveShoppingLinkTool.result(for: event))
        XCTAssertEqual(result.link?.title, "Charlotte's Web")
        XCTAssertEqual(result.link?.url.host, "www.etsy.com")
        XCTAssertEqual(result.link?.url.path, "/search")
        let item = try XCTUnwrap(result.message["item"] as? [String: String])
        XCTAssertEqual(item["type"], "function_call_output")
        XCTAssertEqual(item["call_id"], "call_123")
        XCTAssertEqual(item["output"], #"{"status":"shown","destination":"Etsy search"}"#)
        XCTAssertEqual(LiveShoppingLinkTool.continuation["type"], "response.create")
        XCTAssertNil(
            LiveShoppingLinkTool.result(
                for: LiveCameraEvent(
                    type: "session.output_transcript.delta", delta: "https://example.com", startMs: 1, endMs: 6)))
    }

    func testBookConfigurationErrorsCanBeDistinguishedFromSessionErrors() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let event = try decoder.decode(
            LiveCameraEvent.self,
            from: Data(
                """
                {"type":"error","error":{"client_event_id":"vlens-shop-configure","code":"responses_validation_failed"}}
                """.utf8))
        XCTAssertTrue(LiveShoppingLinkTool.handlesError(clientEventID: event.error?.clientEventId))
        XCTAssertFalse(LiveShoppingLinkTool.handlesError(clientEventID: nil))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(LiveShoppingLinkTool.configuration(webLookup: false)))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(LiveShoppingLinkTool.instructions(webLookup: false)))
    }

    func testGuideCanCreateAContextualSearchAndKeepsHostedSearchExplicit() throws {
        let link = try XCTUnwrap(LiveWebLink.search(for: "Prado Museum Madrid official tickets"))
        let parts = try XCTUnwrap(URLComponents(url: link.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.host, "www.google.com")
        XCTAssertEqual(parts.queryItems?.first?.value, "Prado Museum Madrid official tickets")
        let local = try JSONSerialization.data(withJSONObject: LiveShoppingLinkTool.configuration(webLookup: false))
        let hosted = try JSONSerialization.data(withJSONObject: LiveShoppingLinkTool.configuration(webLookup: true))
        XCTAssertFalse(String(decoding: local, as: UTF8.self).contains("\"type\":\"web_search\""))
        XCTAssertTrue(String(decoding: hosted, as: UTF8.self).contains("\"type\":\"web_search\""))
    }

    func testGuideActionReturnsASeparateSearchAndTransitHandoff() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let event = try decoder.decode(
            LiveCameraEvent.self,
            from: Data(
                #"""
                    {"type":"response.event","event":{"type":"response.output_item.done","item":{
                      "type":"function_call","name":"show_web_search_link","call_id":"call_transit",
                      "arguments":"{\"query\":\"transit to Madrid Atocha\",\"handoff\":\"transit\",\"place\":\"Madrid Atocha\"}"
                    }}}
                """#.utf8))
        let result = try XCTUnwrap(LiveShoppingLinkTool.result(for: event))
        let link = try XCTUnwrap(result.webLink)
        XCTAssertEqual(link.search.url.host, "www.google.com")
        XCTAssertEqual(link.handoff, .transit)
        let url = try XCTUnwrap(link.destination)
        let route = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(route.host, "maps.apple.com")
        let expectedKey = if #available(iOS 18.4, *) { "destination" } else { "daddr" }
        XCTAssertEqual(route.queryItems?.first(where: { $0.name == expectedKey })?.value, "Madrid Atocha")
        let output = (result.message["item"] as? [String: String])?["output"]
        XCTAssertTrue(output?.contains("\"app_handoff\":\"transit\"") == true)
        XCTAssertFalse(output?.contains("https://") == true)
    }

    func testGuideHandlesGeneralTopicsAndUsesOnlyFixedHandoffDestinations() throws {
        let dish = try XCTUnwrap(LiveGuideLink(query: "vegetarian tortilla ingredients Café Azul"))
        XCTAssertNil(dish.destination)
        let painting = try XCTUnwrap(LiveGuideLink(query: "Las Meninas Velázquez Prado collection"))
        XCTAssertNil(painting.destination)
        let ride = try XCTUnwrap(
            LiveGuideLink(query: "Uber ride availability in Madrid", handoff: .uber, place: "https://other.example"))
        XCTAssertEqual(ride.destination?.absoluteString, "https://m.uber.com/looking")
        XCTAssertNil(LiveGuideLink(query: "next train", handoff: .transit, place: "\n")?.destination)
        let stop = try XCTUnwrap(LiveGuideLink(query: "bus departures", handoff: .maps, place: "Stop 5 & Main St"))
        XCTAssertEqual(stop.destination?.host, "maps.apple.com")
        XCTAssertTrue(stop.destination?.absoluteString.contains("Stop%205%20%26%20Main%20St") == true)
    }

    func testGuideShowsPublicHTTPSCitationsFromTheCompletedResponse() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let event = try decoder.decode(
            LiveCameraEvent.self,
            from: Data(
                """
                {"type":"response.event","event":{"type":"response.output_item.done","item":{
                  "id":"msg_1","type":"message","role":"assistant","content":[
                    {"type":"output_text","text":"Official museum tickets.", "annotations":[
                      {"type":"url_citation","url":"https://museum.example.com/tickets","title":"Museum tickets",
                       "start_index":0,"end_index":23},
                      {"type":"url_citation","url":"https://127.0.0.1/","title":"Invalid destination"}
                    ]}
                  ]}}}
                """.utf8))
        let result = try XCTUnwrap(LiveWebResult(event: event))
        XCTAssertEqual(result.links.map(\.host), ["museum.example.com"])
        XCTAssertEqual(result.text.runs.compactMap(\.link).first, result.links.first?.url)
        XCTAssertNil(LiveWebLink(url: "https://museum.example.com@internal.local", title: nil))
    }

    func testGuideSharesTheSelectedCityOnlyWhenProvided() throws {
        let city = try XCTUnwrap(LiveGuideArea(city: "  San   Sebastián  "))
        XCTAssertEqual(city.city, "San Sebastián")
        XCTAssertNil(LiveGuideArea(city: " "))
        XCTAssertNil(LiveGuideArea(city: "Madrid\nCoordinates"))
        let shared = LiveShoppingLinkTool.instructions(webLookup: false, area: city)
        let sharedText = try XCTUnwrap(shared["content"] as? String)
        XCTAssertTrue(sharedText.contains("city from their phone: San Sebastián"))
        XCTAssertTrue(sharedText.contains("unless they name another area"))
        XCTAssertEqual(shared["event_id"] as? String, LiveShoppingLinkTool.instructionsID)
        let skipped = LiveShoppingLinkTool.instructions(webLookup: false)
        XCTAssertTrue((skipped["content"] as? String)?.contains("No phone location was shared") == true)
        XCTAssertFalse((skipped["content"] as? String)?.contains(city.city) == true)
    }

    func testNearbyGoogleSearchIncludesTheSharedCityWithoutChangingOtherSearches() throws {
        let area = try XCTUnwrap(LiveGuideArea(city: "San Sebastián"))
        func searchTitle(local: Bool, area: LiveGuideArea?) throws -> String? {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let event = try decoder.decode(
                LiveCameraEvent.self,
                from: Data(
                    #"""
                    {"type":"response.event","event":{"type":"response.output_item.done","item":{
                      "type":"function_call","name":"show_web_search_link","call_id":"call_local",
                      "arguments":"{\"query\":\"vegetarian cafés\",\"handoff\":\"none\",\"place\":null,\"use_current_city\":\#(local)}"
                    }}}
                    """#.utf8))
            return LiveShoppingLinkTool.result(for: event, area: area)?.webLink?.search.title
        }
        XCTAssertEqual(try searchTitle(local: true, area: area), "vegetarian cafés, San Sebastián")
        XCTAssertEqual(try searchTitle(local: true, area: nil), "vegetarian cafés")
        XCTAssertEqual(try searchTitle(local: false, area: area), "vegetarian cafés")
        XCTAssertEqual(area.localize("cafés in San Sebastian"), "cafés in San Sebastian")
    }

    func testLivePilotUsesItsOwnHTTPSOrigin() throws {
        let production = URL(string: "https://villagelensai.com")!
        let api = VillageAPI(origin: production)
        let pilot = api.liveCameraClient(pilotOrigin: "https://live-camera.example.invalid")

        XCTAssertEqual(try api.endpoint("/api/read/3").host, production.host)
        XCTAssertEqual(try pilot.endpoint("/api/live-camera/config").host, "live-camera.example.invalid")
        XCTAssertTrue(api.liveCameraClient(pilotOrigin: nil) === api)
        XCTAssertTrue(api.liveCameraClient(pilotOrigin: "http://live-camera.example.invalid") === api)
    }

    func testCaptionFragmentsPreserveWordsAndMeasureDelayOnTheSessionTimeline() {
        var transcript = LiveCameraTranscript()
        transcript.append(
            LiveCameraEvent(type: "session.input_transcript.delta", delta: "What", startMs: 20, endMs: 140))
        transcript.append(
            LiveCameraEvent(type: "session.input_transcript.delta", delta: " does it say?", startMs: 140, endMs: 500))
        transcript.append(
            LiveCameraEvent(type: "session.output_transcript.delta", delta: "The sign reads", startMs: 820, endMs: 1000)
        )
        transcript.append(
            LiveCameraEvent(type: "session.output_transcript.delta", delta: " Entrance.", startMs: 1000, endMs: 1100))

        XCTAssertEqual(transcript.captions.map(\.text), ["What does it say?", "The sign reads Entrance."])
        XCTAssertEqual(transcript.replyDelay, 320)
    }

    func testOverlappingCaptionsDoNotReportANegativeDelay() {
        var transcript = LiveCameraTranscript()
        transcript.append(
            LiveCameraEvent(type: "session.input_transcript.delta", delta: "Question", startMs: 0, endMs: 350))
        transcript.append(
            LiveCameraEvent(type: "session.output_transcript.delta", delta: "Early reply", startMs: 300, endMs: 700))
        XCTAssertEqual(transcript.captions.count, 2)
        XCTAssertNil(transcript.replyDelay)
    }

    @MainActor
    func testNativeOfferNegotiatesAudioH264VideoAndEventsBeforeCapture() async throws {
        let candidate = LiveCameraPeer()
        defer { candidate.disconnect() }
        let offer = try await candidate.offer()

        XCTAssertTrue(offer.contains("m=audio "))
        XCTAssertTrue(offer.contains("m=video "))
        XCTAssertTrue(offer.localizedCaseInsensitiveContains("H264/90000"))
        XCTAssertTrue(offer.contains("m=application "))

        let factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let answerer = try XCTUnwrap(factory.peerConnection(with: config, constraints: constraints, delegate: nil))
        defer { answerer.close() }
        try await answerer.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: offer))
        let answer = try await answerer.answer(for: constraints)
        try await answerer.setLocalDescription(answer)
        try await candidate.apply(answer.sdp)
        XCTAssertTrue(answer.sdp.contains("a=recvonly"))
    }
}
