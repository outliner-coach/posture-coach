import Foundation

func testGemini() throws {
    let model = try Gemini.modelID("google/gemini-3.8-flash")
    assert(model == "gemini-3.8-flash")
    for bad in ["", "google/", "gemini-x/foo", "gemini-test?key=x", "gemini-x:other"] {
        assert((try? Gemini.modelID(bad)) == nil)
    }
    let variable = try Gemini.parseKey("# GEMINI_API_KEY=ignore\nOTHER_GEMINI_API_KEY=ignore\nexport GEMINI_API_KEY = 'fixture' # comment")
    assert(variable == "fixture")
    assert((try? Gemini.parseKey("GEMINI_API_KEY=\"\"")) == nil)
    assert((try? Gemini.parseKey("OTHER_KEY=fixture")) == nil)

    let keys = ["head", "chin", "alignment", "shoulders", "torso", "shoulderRounding", "upperBodyFlexion"]
    func fixture(_ ratings: [String], personPresent: Bool? = true, targetAmbiguous: Bool? = false, reason: String = "근거",
                 finish: String = "STOP", estimated: Set<String>? = []) throws -> Data {
        var fields: [String: Any] = ["observation": "관찰", "tip": "안내"]
        if let personPresent { fields["personPresent"] = personPresent }
        if let targetAmbiguous { fields["targetAmbiguous"] = targetAmbiguous }
        for (key, rating) in zip(keys, ratings) {
            var finding: [String: Any] = ["rating": rating, "reason": reason]
            if let estimated { finding["estimated"] = estimated.contains(key) }
            fields[key] = finding
        }
        let text = String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
        return try JSONSerialization.data(withJSONObject: [
            "candidates": [["finishReason": finish, "content": ["parts": [
                ["thought": true, "text": "ignored"], ["text": text]
            ]]]]
        ])
    }

    let original = Array(repeating: "balanced", count: 5)
    let revised = try Gemini.decode(fixture(original + ["slight", "slight"]), status: 200)
    assert(revised.score == 93)
    assert(revised.factors.suffix(2).map { $0.title } == ["어깨 말림", "상체 굽힘"])
    let excluded = try Gemini.decode(fixture(original + ["unseen", "unseen"]), status: 200)
    assert(excluded.score == 100 && excluded.factors.suffix(2).allSatisfy { $0.score == nil })
    assert((try? Gemini.decode(fixture(original), status: 200)) == nil)
    assert((try? Gemini.decode(fixture(original + ["slight"]), status: 200)) == nil)

    let mixed = ["balanced", "slight", "noticeable", "marked", "unseen", "unseen", "unseen"]
    let answer = try Gemini.decode(fixture(mixed), status: 200)
    assert(answer.observation == "관찰" && answer.tip == "안내")
    assert(answer.factors.map { $0.score } == [100, 75, 50, 25, nil, nil, nil])
    assert(answer.factors.allSatisfy { $0.reason == "근거" })
    assert(answer.score == 63 && answer.status == .adjust)
    assert((try? Gemini.decode(fixture(mixed, estimated: nil), status: 200)) == nil)
    let partial = ["balanced", "noticeable", "unseen", "unseen", "unseen", "unseen", "unseen"]
    let weighted = try Gemini.decode(fixture(partial, estimated: ["chin", "torso"]), status: 200)
    assert(weighted.factors.map { $0.estimated } == [false, true, false, false, false, false, false])
    assert(weighted.score == 83 && weighted.status == .good)
    let indirect = try Gemini.decode(fixture(partial, estimated: ["head", "chin"]), status: 200)
    assert(indirect.score == 75 && indirect.status == .adjust)

    let unseen = Array(repeating: "unseen", count: keys.count)
    do {
        _ = try Gemini.decode(fixture(unseen, personPresent: false), status: 200)
        assertionFailure("Expected noPerson for an empty scene")
    } catch Gemini.Failure.noPerson {
        assert(Gemini.Failure.noPerson.localizedDescription == "사진에서 사람을 찾지 못해 검사를 중단했어요.")
    }
    for ratings in [unseen, mixed] {
        do {
            _ = try Gemini.decode(fixture(ratings, targetAmbiguous: true), status: 200)
            assertionFailure("Ambiguous subjects must not receive an assessment")
        } catch Gemini.Failure.targetAmbiguous {}
    }
    assert((try? Gemini.decode(fixture(mixed, targetAmbiguous: nil), status: 200)) == nil)
    assert((try? Gemini.decode(fixture(mixed, personPresent: nil), status: 200)) == nil)

    let cases: [([String], Int?, Verdict)] = [
        ([], nil, .unclear),
        (["balanced"], nil, .unclear),
        (["marked"], nil, .unclear),
        (["balanced", "slight"], 88, .good),
        (["slight", "slight"], 75, .adjust),
        (["balanced", "balanced", "noticeable"], 83, .adjust)
    ]
    for (visible, score, verdict) in cases {
        let ratings = visible + Array(repeating: "unseen", count: keys.count - visible.count)
        let result = try Gemini.decode(fixture(ratings), status: 200)
        assert(result.score == score && result.status == verdict)
    }
    assert((try? Gemini.decode(fixture(["balanced"]), status: 200)) == nil)
    assert((try? Gemini.decode(fixture(Array(repeating: "unknown", count: keys.count)), status: 200)) == nil)
    assert((try? Gemini.decode(fixture(mixed, reason: " "), status: 200)) == nil)
    assert((try? Gemini.decode(fixture(mixed, finish: "MAX_TOKENS"), status: 200)) == nil)
    let config = Gemini.sessionConfiguration()
    assert(config.timeoutIntervalForRequest == 120 && config.timeoutIntervalForResource == 120)
    for id in ["google/gemini-3.8-flash", "gemini-3.8-flash", "gemini-3.8-flash-lite", "gemini-2.5-flash"] {
        let request = try Gemini.makeRequest(image: Data([1]), model: id, key: "fixture")
        assert(request.timeoutInterval == 120)
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let generation = body["generationConfig"] as! [String: Any]
        let schema = generation["responseSchema"] as! [String: Any]
        let required = schema["required"] as! [String]
        let properties = schema["properties"] as! [String: Any]
        assert(required.contains("targetAmbiguous"))
        assert((properties["targetAmbiguous"] as? [String: String])?["type"] == "BOOLEAN")
        for key in keys {
            assert(required.contains(key))
            let finding = properties[key] as! [String: Any]
            assert(finding["required"] as? [String] == ["rating", "estimated", "reason"])
        }
        if id.hasSuffix("3.8-flash") {
            assert((generation["thinkingConfig"] as? [String: String])?["thinkingLevel"] == "LOW")
        } else {
            assert(generation["thinkingConfig"] == nil)
        }
    }
    guard case .timeout = Gemini.Failure.transport(URLError(.timedOut)) else {
        return assertionFailure("Expected timeout")
    }
    assert(Gemini.Failure.timeout.isTransient)
    assert(!Gemini.Failure.noPerson.isTransient)
    for code: URLError.Code in [.networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed,
                                .cannotConnectToHost, .cannotFindHost, .serverCertificateUntrusted,
                                .secureConnectionFailed, .cancelled] {
        let failure = Gemini.Failure.transport(URLError(code))
        assert(failure.localizedDescription.contains(String(code.rawValue)))
        assert(failure.isTransient == ![.serverCertificateUntrusted, .secureConnectionFailed, .cancelled].contains(code))
    }
    for code in [200, 302, 400, 401, 403, 404, 408, 429, 500, 502, 503, 504] {
        do {
            _ = try Gemini.decode(Data("private-fixture".utf8), status: code)
            assertionFailure("Expected failure")
        } catch let failure as Gemini.Failure {
            assert(failure.isTransient == [408, 429, 500, 502, 503, 504].contains(code))
            assert(!failure.localizedDescription.contains("private-fixture"))
        }
    }
}
