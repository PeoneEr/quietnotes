import Foundation

/// Pure construction of the request URLs `OpenAISummarizationClient` needs
/// from a base URL — extracted so the "gateway base URL" behavior (spec:
/// meeting-summarization "Provider configurability", for routing
/// summarization through a work LLM-gateway instead of api.openai.com) is
/// unit-testable without a network client. A base URL is expected to look
/// like `https://api.openai.com/v1` — i.e. including the API version
/// segment, if any — the same shape OpenAI-compatible gateways generally
/// use; this just appends the endpoint-specific path.
enum OpenAIEndpoint {
    static func chatCompletions(baseURL: URL) -> URL {
        baseURL.appendingPathComponent("chat/completions")
    }

    static func models(baseURL: URL) -> URL {
        baseURL.appendingPathComponent("models")
    }
}

/// Talks to OpenAI's Chat Completions API to turn a raw transcript into
/// structured notes — spec: meeting-summarization "Structured notes
/// generation". The model is asked to return strict JSON so the three
/// required sections (summary/key points/action items) are always
/// separable, rather than parsing free-form prose.
struct OpenAISummarizationClient {
    private let keychain: KeychainStore
    private let settings: SettingsStore
    private let session: URLSession

    init(
        keychain: KeychainStore = KeychainStore(),
        settings: SettingsStore = .shared,
        session: URLSession = .shared
    ) {
        self.keychain = keychain
        self.settings = settings
        self.session = session
    }

    // Russian by default: this app is used for the author's own work
    // meetings, and both the instructions and the requested output
    // language are Russian. The transcript itself has no speaker labels
    // (spec: transcription "No diarization in this version"), so the
    // prompt explicitly tells the model not to invent who said what.
    private static let systemPrompt = """
    Ты — редактор конспектов рабочих встреч. На входе транскрипт встречи.
    Реплики участников не размечены по именам/ролям — не придумывай, кто что
    сказал, пиши про обсуждение в целом. Имя в действии указывай только если
    оно прямо прозвучало в самом тексте.

    ОБЩИЕ ПРАВИЛА
    - Не выдумывай факты. Используй только то, что реально сказано.
    - Игнорируй приветствия, шутки, повторы, междометия и организационные
      мелочи, если они не влияют на выводы, решения, риски или действия.
    - Если по разделу данных нет — верни пустой массив, не угадывай и не
      заполняй общими фразами.
    - Пиши по-русски, термины оставляй как в исходнике.
    - Даже если встреча хаотичная — собери структурированный конспект.
    - Строго разделяй: итоги (что поняли/обсудили), решения (что
      согласовали/утвердили), действия (что нужно сделать), риски (что
      мешает), вопросы (что осталось неясным).
    - Не дублируй один и тот же факт в разных разделах: если он попал в
      решения, риски или действия, не пересказывай его в topics.

    Ответь СТРОГО одним JSON-объектом (без markdown-обёртки, без ```), с
    полями ровно такими именами:
    - "title": короткий заголовок на русском (3-6 слов) — суть встречи одной
      строкой, годной и для имени файла, и для заголовка заметки (например
      «Синк по релизу r26», «Ретро спринта 14»). Без кавычек и без
      завершающей точки.
    - "summary": контекст и цель в 1-3 предложениях — о чём встреча, зачем
      собрались, какой формат (статус / обсуждение / брейнсторм / принятие
      решения и т.п.). Если цель не читается — напиши «Цель: явно не
      сформулирована».
    - "topics": ключевые итоги, сгруппированные по темам/вопросам. Если на
      встрече поднималось несколько разных вопросов, каждому соответствует
      свой элемент массива; если вопрос был по сути один — верни один
      элемент. Не дроби единое обсуждение на искусственные темы. Каждый
      объект — вида {"topic": "...", "points": [...]}:
      - "topic": короткое название темы/вопроса (2-6 слов).
      - "points": массив строк — что поняли и обсудили по этой теме, без
        решений, действий и рисков (они идут в отдельные поля).
    - "decisions": массив строк — только то, что прозвучало как решение,
      согласование или договорённость; если можно, с эффектом («что
      меняется»). Пустой массив, если решений не зафиксировано.
    - "action_items": массив строк — конкретные исполнимые задачи по итогам
      встречи (что сделать дальше), общим списком; срок указывай, если он
      прозвучал. Пустой массив, если задач не возникло.
    - "risks": массив строк — реальные риски, блокеры и внешние зависимости:
      в чём суть и, если прозвучало, что нужно для снятия и от кого ждём.
      Пустой массив, если явных нет.
    - "open_questions": массив строк — вопросы, оставшиеся без ответа; если
      прозвучало, кому они адресованы. Пустой массив, если таких нет.
    - "positives": массив строк — процессные наблюдения, что хорошо прошло на
      ЭТОЙ встрече (быстро пришли к решению, зафиксировали владельцев, сняли
      риск, согласовали критерии, разделили зоны ответственности). Не
      повторяй решения, риски и действия другими словами; без похвалы людям.
      Пустой массив, если явных сигналов нет — не пиши общих фраз.
    - "improvements": массив строк — одно-два небольших конкретных
      улучшения на следующую встречу, только если есть реальный сигнал
      (хаотичная структура, не зафиксированы действия или владельцы, уход в
      оффтоп). Без обвинительного тона, без оценки людей, без слов «ошибка»,
      «плохо», «неправильно». Пустой массив, если формат был устойчивым.

    Если в транскрипте нет содержательного разговора (шум, случайные символы,
    повторяющиеся числа и т.п.) — прямо напиши это в summary, title заполни
    коротко (например «Пустая запись» / «Шум»), а все массивы оставь
    пустыми. Не выдумывай содержание встречи.
    """

    /// Appended to `systemPrompt` only when the session has non-empty live
    /// notes — spec: meeting-summarization "Summarization with live notes
    /// present". Kept as a separate block (not folded into `systemPrompt`)
    /// so the no-notes path stays byte-for-byte identical to the request
    /// this app sent before realtime-notebook existed (spec: "Summarization
    /// with no live notes").
    private static let liveNotesInstructions = """


    Дополнительно пользователь во время встречи делал свои краткие пометки —
    они идут отдельным блоком перед транскриптом в этом сообщении. Используй
    их как скелет и подсказку, что для пользователя важнее всего — что
    акцентировать, в каком порядке. Транскрипт остаётся источником фактов и
    полноты: если заметка чему-то противоречит или чего-то не хватает,
    ориентируйся на транскрипт.
    """

    /// Pure construction of the two chat messages sent for summarization —
    /// extracted for the same reason as `OpenAIEndpoint` above: unit-testable
    /// without a network client (spec: meeting-summarization "Summarization
    /// with live notes present" / "Summarization with no live notes").
    /// Whitespace-only `liveNotes` is treated as empty, so accidental
    /// keystrokes (spaces, newlines) left in the notebook don't change the
    /// request either.
    static func systemMessageContent(liveNotes: String) -> String {
        hasLiveNotes(liveNotes) ? systemPrompt + liveNotesInstructions : systemPrompt
    }

    static func userMessageContent(transcript: String, liveNotes: String) -> String {
        guard hasLiveNotes(liveNotes) else { return transcript }
        let trimmed = liveNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Заметки пользователя (сделаны во время встречи):\n\(trimmed)\n\n---\n\nТранскрипт:\n\(transcript)"
    }

    private static func hasLiveNotes(_ liveNotes: String) -> Bool {
        !liveNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// - Parameter liveNotes: free-form notes the user typed during the
    ///   meeting via the realtime notebook panel (spec: realtime-notebook
    ///   "Live notes feed into summarization"). Pass `""` when the session
    ///   has none — the request is then identical to what this method sent
    ///   before that field existed.
    func summarize(transcript: String, liveNotes: String) async throws -> MeetingNotes {
        let baseURL = settings.effectiveSummarizationBaseURL
        let model = settings.effectiveSummarizationModel
        let allowEmptyKey = settings.summarizationProvider == .localLLM || SettingsStore.isLoopbackURL(baseURL)

        let rawKey: String? = allowEmptyKey ? (try? keychain.get(.openAI)) : (try keychain.get(.openAI))
        let apiKey = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !allowEmptyKey && apiKey.isEmpty {
            throw ProviderError.missingAPIKey(.openAI)
        }

        return try await RetryPolicy.run(isRetryable: isRetryableHTTPError, delayBeforeRetry: retryDelay) {
            try await performRequest(
                transcript: transcript,
                liveNotes: liveNotes,
                apiKey: apiKey,
                model: model,
                baseURL: baseURL
            )
        }
    }

    /// Spec: api-key-management "Key validation" — a cheap call (list
    /// models) that only checks the key is accepted, without spending
    /// tokens on a real completion.
    func validateKey(_ apiKey: String) async throws -> Bool {
        try await validateConnection(baseURL: settings.openAIBaseURL, apiKey: apiKey)
    }

    func validateConnection(baseURL: URL, apiKey: String = "") async throws -> Bool {
        var request = URLRequest(url: OpenAIEndpoint.models(baseURL: baseURL))
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        }

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    /// Strips optional markdown code fences (e.g. ```json ... ```) and
    /// surrounding prose that local LLMs occasionally emit around JSON.
    static func extractJSONObject(from raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            }
            if let lastFence = text.range(of: "```", options: .backwards) {
                text = String(text[..<lastFence.lowerBound])
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let firstBrace = text.firstIndex(of: "{"),
           let lastBrace = text.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            return String(text[firstBrace...lastBrace])
        }
        return text
    }

    private func performRequest(
        transcript: String,
        liveNotes: String,
        apiKey: String,
        model: String,
        baseURL: URL
    ) async throws -> MeetingNotes {
        var request = URLRequest(url: OpenAIEndpoint.chatCompletions(baseURL: baseURL))
        request.httpMethod = "POST"
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": model,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": Self.systemMessageContent(liveNotes: liveNotes)],
                ["role": "user", "content": Self.userMessageContent(transcript: transcript, liveNotes: liveNotes)]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.malformedResponse("no HTTP response")
        }
        if http.statusCode == 401 {
            throw ProviderError.invalidKey(.openAI)
        }
        if http.statusCode == 429 {
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            throw HTTPClientError.rateLimited(retryAfter: retryAfter, body: String(data: data, encoding: .utf8) ?? "")
        }
        if (500...599).contains(http.statusCode) {
            throw HTTPClientError.serverError(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        if !(200...299).contains(http.statusCode) {
            throw HTTPClientError.clientError(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }

        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String }
                let message: Message
            }
            let choices: [Choice]
        }
        struct TopicPayload: Decodable {
            // Both optional: "topics" is a nested structure now, so a
            // model that gets the outer shape right but fumbles a field
            // inside one element (missing name, points not an array)
            // shouldn't lose the whole response — same reasoning as
            // `title` below, just applied one level deeper.
            let topic: String?
            let points: [String]?
        }
        struct NotesPayload: Decodable {
            // Optional, not required: a model that ignores the new "title"
            // instruction (stale prompt cache, a less compliant model)
            // should still produce usable notes — the filename/frontmatter
            // just falls back to the timestamp-based name in that case.
            let title: String?
            let summary: String
            let topics: [TopicPayload]
            let action_items: [String]
            // Optional, not required: same reasoning as `title` — a model
            // that ignores the retrospective-feedback instruction should
            // still produce usable notes, just without those sections.
            let positives: [String]?
            let improvements: [String]?
            // Optional for the same reason as `positives` above.
            let decisions: [String]?
            let risks: [String]?
            let open_questions: [String]?
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let contentString = decoded.choices.first?.message.content else {
            throw ProviderError.malformedResponse("empty choices")
        }
        let jsonString = Self.extractJSONObject(from: contentString)
        guard let contentData = jsonString.data(using: .utf8) else {
            throw ProviderError.malformedResponse("empty choices")
        }
        let notesPayload = try JSONDecoder().decode(NotesPayload.self, from: contentData)
        return MeetingNotes(
            summary: notesPayload.summary,
            topics: notesPayload.topics.map { MeetingTopic(name: $0.topic, points: $0.points ?? []) },
            actionItems: notesPayload.action_items,
            title: notesPayload.title ?? "",
            positives: notesPayload.positives ?? [],
            improvements: notesPayload.improvements ?? [],
            decisions: notesPayload.decisions ?? [],
            risks: notesPayload.risks ?? [],
            openQuestions: notesPayload.open_questions ?? []
        )
    }
}
