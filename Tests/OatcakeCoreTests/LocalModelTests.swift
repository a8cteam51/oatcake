import AVFoundation
import CryptoKit
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct LocalModelTests {
    @Test func localModelsOnly() async throws {
        // This Mac, a machine on your network, or a private address.
        for address in ["http://localhost:11434/v1", "http://127.0.0.1:1234/v1", "http://[::1]:8080/v1", "http://mac-studio:11434/v1", "http://ollama/v1",
                        "http://studio.local:11434/v1", "http://192.168.1.20:11434/v1", "http://10.0.0.5/v1", "https://172.20.1.1/v1"] {
            #expect(isLocalEndpoint(address), "\(address)")
        }
        // Anyone else's service, or not an address at all.
        for address in ["https://api.openai.com/v1", "https://openrouter.ai/api/v1", "http://8.8.8.8/v1", "http://172.32.0.1/v1",
                        "https://localhost.example.com/v1", "ftp://localhost/v1", "localhost:11434", "",
                        // A public address written as one number isn't a machine's name.
                        "http://134744072/v1", "http://0x08080808/v1",
                        // Nor one with a leading zero, which is read two ways.
                        "http://010.8.8.8/v1", "http://0177.0.0.1/v1"] {
            #expect(!isLocalEndpoint(address), "\(address)")
        }
        // A server of your own pointed somewhere else is refused before anything is sent.
        var config = LlmConfig(model: LlmConfig.ownServer)
        config.own.baseUrl = "https://api.openai.com/v1"
        config.own.model = "gpt"
        await #expect(throws: OatcakeError(notLocalMessage)) {
            _ = try await withModel(config, tokens: 100) { chat, _ in try await chat.complete([ChatMessage("user", "Hello")]) }
        }
        // No key is kept for a model any more.
        #expect(SecretName.allCases.map(\.rawValue) == ["calendar"])
    }

    /// The estimate isn't under what a transcript takes, in English or in the languages Qwen3 cuts up
    /// finest, and for English isn't so far over that a long call is done in more parts than it needs.
    /// Made-up transcripts, each with its count in Qwen3's own tokenizer and in the one Qwen3.5, Qwen3.6
    /// and Qwen4 share (their tokenizer.json on Hugging Face, December 2026). By its bytes alone, as it
    /// was, Hindi came to four fifths of Qwen3's count, and Greek and short turns to less.
    @Test func tokenEstimateIsntUnderTheRealCount() throws {
        let samples: [(name: String, text: String, qwen3: Int, qwen35: Int)] = [
            ("English", "**[00:05] John Doe:** Morning. Before we start, can you tell me where the supplier contract has got to? I had a note that it was due back on Friday.\n\n**[00:22] Jane Doe:** It came back yesterday afternoon. They've accepted the shorter notice period, but they want the price reviewed every twelve months instead of every two years.\n\n**[00:39] John Doe:** I'm not keen on that. If the review only goes upwards we'll be paying a good deal more by the third year.\n\n**[00:56] Jane Doe:** I said the same. I can ask for a cap, say three per cent, and send you the wording before the end of the week.", 158, 161),
            ("English, very short turns", "**[00:05] John Doe:** Yes.\n\n**[00:08] Jane Doe:** Okay.\n\n**[00:11] John Doe:** Right, so, the budget?\n\n**[00:14] Jane Doe:** Mm, not yet.\n\n**[00:17] John Doe:** When?\n\n**[00:20] Jane Doe:** Friday.\n\n**[00:23] John Doe:** Fine by me.\n\n**[00:26] Jane Doe:** Good.\n\n**[00:29] John Doe:** And the logo?\n\n**[00:32] Jane Doe:** Jane has it.\n\n**[00:35] John Doe:** Great.\n\n**[00:38] Jane Doe:** Anything else?\n\n**[00:41] John Doe:** No.\n\n**[00:44] Jane Doe:** Same time next week?\n\n**[00:47] John Doe:** Yes, two o'clock.\n\n**[00:50] Jane Doe:** Bye.", 231, 246),
            ("English, short turns among longer", "**[00:05] John Doe:** Right, are we all here?\n\n**[00:11] Jane Doe:** Yes.\n\n**[00:17] John Doe:** Good. So the first thing is the budget for the spring, which I sent round on Monday.\n\n**[00:23] Jane Doe:** Mm-hm.\n\n**[00:29] John Doe:** It came out about four per cent over, mostly because of the venue.\n\n**[00:35] Jane Doe:** Okay. Can we get that down?\n\n**[00:41] John Doe:** Maybe. I'll ring them this afternoon and ask what they can do without the evening.\n\n**[00:47] Jane Doe:** Great.\n\n**[00:53] John Doe:** And the speakers?\n\n**[00:59] Jane Doe:** Two confirmed, one still thinking about it.\n\n**[01:05] John Doe:** Who's that?\n\n**[01:11] Jane Doe:** The one from Leeds.\n\n**[01:17] John Doe:** Ah, okay. Let me know by Thursday, then, because the programme goes to print.\n\n**[01:23] Jane Doe:** Will do.\n\n**[01:29] John Doe:** Thanks.\n\n**[01:35] Jane Doe:** Anything else?\n\n**[01:41] John Doe:** No, that's it.", 319, 335),
            ("Hindi", "**[00:05] John Doe:** नमस्ते। शुरू करने से पहले, क्या आप बता सकते हैं कि आपूर्तिकर्ता वाले अनुबंध का क्या हुआ? मुझे याद है कि वह शुक्रवार तक वापस आना था।\n\n**[00:22] Jane Doe:** वह कल दोपहर को वापस आ गया। उन्होंने कम समय की सूचना अवधि मान ली है, लेकिन वे चाहते हैं कि कीमत की समीक्षा दो साल की जगह हर बारह महीने में हो।\n\n**[00:39] John Doe:** मुझे यह ठीक नहीं लगता। अगर समीक्षा में कीमत केवल बढ़ेगी तो तीसरे साल तक हम बहुत ज़्यादा पैसे दे रहे होंगे।\n\n**[00:56] Jane Doe:** मैंने भी यही कहा था। मैं एक सीमा माँग सकती हूँ, मान लीजिए तीन प्रतिशत, और हफ़्ते के अंत से पहले आपको उसका मसौदा भेज दूँगी।", 512, 243),
            ("Hindi, names and all", "**[00:05] जॉन डो:** ज़रूर भेजिए। दूसरी बात दफ़्तर बदलने की है। मकान मालिक ने हमें दूसरी मंज़िल देने का प्रस्ताव रखा है, जो ज़रूरत से बड़ी है पर उसमें बैठक का अच्छा कमरा है।\n\n**[00:22] जेन डो:** उसे चलाने में कितना खर्च आएगा? पिछली जगह काग़ज़ पर सस्ती थी, फिर बिजली का बिल आ गया।\n\n**[00:39] जॉन डो:** सब कुछ मिलाकर लगभग चौदह सौ प्रति माह। मैं उनसे पिछले दो साल के बिल मँगवा लूँगा ताकि हम जाँच सकें।", 373, 197),
            ("Arabic", "**[00:05] John Doe:** صباح الخير. قبل أن نبدأ، هل يمكنك أن تخبرني أين وصل عقد المورد؟ كان لدي ملاحظة بأنه سيعود يوم الجمعة.\n\n**[00:22] Jane Doe:** وصل أمس بعد الظهر. لقد وافقوا على فترة الإشعار الأقصر، لكنهم يريدون مراجعة السعر كل اثني عشر شهرًا بدلًا من كل سنتين.\n\n**[00:39] John Doe:** لا يعجبني ذلك. إذا كانت المراجعة ترفع السعر فقط فسندفع أكثر بكثير بحلول السنة الثالثة.\n\n**[00:56] Jane Doe:** قلت الشيء نفسه. يمكنني أن أطلب حدًا أقصى، لنقل ثلاثة في المئة، وأرسل إليك الصياغة قبل نهاية الأسبوع.", 188, 167),
            ("Japanese", "**[00:05] John Doe:** おはようございます。始める前に、仕入れ先との契約がどうなったか教えてもらえますか。金曜日までに戻ってくる予定だったと思います。\n\n**[00:22] Jane Doe:** 昨日の午後に戻ってきました。短い通知期間には同意してくれましたが、価格の見直しを二年ごとではなく十二か月ごとにしたいそうです。\n\n**[00:39] John Doe:** それはあまり気が進みませんね。見直しで値段が上がるだけなら、三年目にはかなり多く払うことになります。\n\n**[00:56] Jane Doe:** 私も同じことを言いました。上限を、たとえば三パーセントにしてもらうよう頼んで、週末までに文面をお送りします。", 187, 161),
            ("Greek", "**[00:05] John Doe:** Καλημέρα. Πριν ξεκινήσουμε, μπορείς να μου πεις τι έγινε με τη σύμβαση του προμηθευτή; Είχα σημειώσει ότι θα επέστρεφε την Παρασκευή.\n\n**[00:22] Jane Doe:** Επέστρεψε χθες το απόγευμα. Δέχτηκαν τη μικρότερη προθεσμία, αλλά θέλουν η τιμή να αναθεωρείται κάθε δώδεκα μήνες αντί για κάθε δύο χρόνια.", 261, 124),
        ]
        for (name, text, qwen3, qwen35) in samples {
            let estimate = LocalModels.tokens(in: text)
            // A call that's nothing but turns of a word or two isn't one anybody has: near enough will do.
            let least = name == "English, very short turns" ? max(qwen3, qwen35) * 9 / 10 : max(qwen3, qwen35)
            #expect(estimate >= least, "\(name): \(estimate) for \(qwen3) and \(qwen35)")
        }
        let english = try #require(samples.first)
        #expect(Double(LocalModels.tokens(in: english.text)) <= 1.3 * Double(english.qwen3))
        // Text with nothing in it that counts for more is measured as it was.
        #expect(LocalModels.tokens(in: String(repeating: "a", count: 3_300)) == 1_001 && LocalModels.tokens(in: "") == 1)
    }

    /// Settings › Models says nothing is sent anywhere only for a model Oatcake runs itself.
    @Test func whereTheModelRuns() {
        for choice in LocalModels.all {
            #expect(whereModelRuns(LlmConfig(model: choice.id)) == "It runs on this Mac; nothing from your calls is sent anywhere.", "\(choice.id)")
        }
        // A server of your own is sent what the model reads, on this Mac or not: docs/security.md lists it.
        let own = whereModelRuns(LlmConfig(model: LlmConfig.ownServer))
        #expect(!own.contains("on this Mac") && !own.contains("nothing"))
        for sent in ["transcripts", "summaries", "to-dos", "your notes"] { #expect(own.contains(sent), "\(sent)") }
    }

    /// Which model a Mac starts with, and how much it's given to read at once, go by its memory.
    @Test func modelsByMemory() throws {
        // The list is best first: the recommendation is the first that fits and isn't an older model
        // kept for those who chose it, and nothing before it in the list would have fitted.
        for memory in [8.0, 16, 18, 24, 32, 36, 48, 64, 128] {
            let pick = LocalModels.recommended(memory: memory)
            #expect(!pick.legacy && LocalModels.fits(pick, memory: memory), "\(memory) GB")
            #expect(!LocalModels.all.prefix { $0 != pick }.contains { !$0.legacy && LocalModels.fits($0, memory: memory) }, "\(memory) GB")
        }
        // Qwen3.6 35B-A3B where it fits, from 32 GB; Qwen3.5 4B below that. Gemma 4 is there to choose
        // instead, never to start with. Qwen3 is kept for those who chose it.
        let large = try #require(LocalModels.find("qwen3.6-35b-a3b")), small = try #require(LocalModels.find("qwen3.5-4b"))
        for memory in [8.0, 16, 18, 24] { #expect(LocalModels.recommended(memory: memory) == small, "\(memory) GB") }
        for memory in [32.0, 36, 48, 64, 128] { #expect(LocalModels.recommended(memory: memory) == large, "\(memory) GB") }
        #expect(LocalModels.all.filter(\.legacy).map(\.id) == ["qwen3-8b", "qwen3-4b"])
        let gemma = try #require(LocalModels.find("gemma-4-26b-a4b")), smallGemma = try #require(LocalModels.find("gemma-4-12b"))
        #expect(!gemma.legacy && !smallGemma.legacy)
        #expect(!LocalModels.fits(gemma, memory: 18) && LocalModels.fits(gemma, memory: 24))
        #expect(!LocalModels.fits(smallGemma, memory: 8) && LocalModels.fits(smallGemma, memory: 16))
        // Each starts with the reasoning that suited it: Qwen3 as before; Qwen4 for summaries, to-dos and
        // drafts for sharing, which start as summaries do; the other newer ones with none, as they reason
        // for minutes before a summary that's no better for it.
        let none = LlmConfig.Reasoning(summary: false, todos: false, names: false, ask: false, sharing: false)
        let qwen4 = try #require(LocalModels.find("qwen4-35b-a3b"))
        #expect(qwen4.reasoning == with(none) { $0.summary = true; $0.todos = true; $0.sharing = true })
        #expect(LocalModels.all.allSatisfy { $0 == qwen4 || $0.reasoning == ($0.legacy ? LlmConfig.Reasoning() : none) })
        // Qwen4 35B-A3B needs more than Qwen3.6, which comes before it, so it's only ever chosen. Its
        // download is all its files. Its memory would fit a Mac with 32 GB, but it hasn't been tried on
        // one, so it fits from 36 GB. No other model asks for more than its memory.
        #expect(qwen4.downloadSize == "34.9 GB")
        #expect(!LocalModels.fits(qwen4, memory: 24) && !LocalModels.fits(qwen4, memory: 32) && LocalModels.fits(qwen4, memory: 36))
        #expect(qwen4.memory(context: 16_384) <= 32 - 6 && qwen4.memory(context: 16_384) > large.memory(context: 16_384))
        #expect(LocalModels.all.allSatisfy { $0 == qwen4 || $0.minimumMemory == nil })
        let qwen3 = try #require(LocalModels.find("qwen3-8b"))
        #expect(!LocalModels.fits(qwen3, memory: 8) && LocalModels.fits(qwen3, memory: 16))
        #expect(LocalModels.maxContext(qwen3, memory: 16) == 32_768 && LocalModels.maxContext(qwen3, memory: 36) == 131_072)
        // The smallest window that holds the job, so no more memory is taken than it needs.
        #expect(LocalModels.context(forTokens: 3_000) == 8_192 && LocalModels.context(forTokens: 20_000) == 24_576)
        #expect(LocalModels.context(forTokens: 500_000) == 131_072)
        // A window stretched past the model's own is for a text that needs it: a job that fits never
        // borrows a server that's running stretched, and a bigger window of the same kind is shared.
        #expect(qwen3.stretch(32_768) == 1 && qwen3.stretch(49_152) == 2 && qwen3.stretch(131_072) == 4)
        #expect(qwen3.serves(running: 32_768, needed: 8_192) && qwen3.serves(running: 65_536, needed: 49_152))
        #expect(!qwen3.serves(running: 49_152, needed: 32_768) && !qwen3.serves(running: 16_384, needed: 32_768))
        // A model trained on a longer text is never stretched for one Oatcake would send it.
        for model in LocalModels.all where model.nativeContext >= 131_072 {
            #expect(model.stretch(131_072) == 1 && model.serves(running: 131_072, needed: 8_192))
        }
        // The files are the ones that were measured: a fixed revision, with its size and checksum, from
        // Qwen, from llama.cpp's own conversions of Qwen's models, or from Google; each with a name of its own.
        for model in LocalModels.all {
            for file in model.files {
                #expect(["Qwen", "ggml-org", "google"].contains { file.url.hasPrefix("https://huggingface.co/\($0)/") })
                #expect(file.url.range(of: #"/resolve/[0-9a-f]{40}/"#, options: .regularExpression) != nil && file.url.hasSuffix("/" + file.name))
                #expect(file.sha256.count == 64)
            }
            // A model's parts and its prediction layer come from the one revision.
            #expect(Set(model.files.map { $0.url.dropLast($0.name.count) }).count == 1)
            #expect(model.files.reduce(0) { $0 + $1.bytes } > 2_000_000_000)
            // llama.cpp finds a model's parts beside its first by their names.
            if !model.parts.isEmpty {
                let of = String(format: "-of-%05d.gguf", model.parts.count + 1)
                for (i, file) in model.files.prefix(model.parts.count + 1).enumerated() { #expect(file.name.hasSuffix(String(format: "-%05d", i + 1) + of)) }
            }
        }
        let names = LocalModels.all.flatMap(\.files).map(\.name)
        #expect(Set(names).count == names.count && Set(LocalModels.all.map(\.id)).count == LocalModels.all.count)
        // A model that reasons at length gets room for it; a server of your own gets what Qwen3 does.
        for model in LocalModels.all { #expect(replyRoom(LlmConfig(model: model.id)) == model.replyTokens && model.replyTokens >= replyTokens) }
        #expect(replyRoom(LlmConfig(model: LlmConfig.ownServer)) == replyTokens)
    }

    /// What goes to the model's server: its makers' sampling for each mode, its reasoning switch, the
    /// shape a reply must fit, and the key Oatcake made up for its own server.
    @Test func requests() async throws {
        let server = try await StandIn.model { _ in "<think>\nLet me see.\n</think>\n\nOK" }
        let qwen3 = try #require(LocalModels.find("qwen3-8b"))
        let own = LocalChat(baseUrl: server.address + "/v1", model: "qwen3-8b", key: "made-up", sampling: (qwen3.thinking, qwen3.direct))
        #expect(await own.isReady() && server.requests.last?.path == "/health")
        #expect(try await own.complete([ChatMessage("system", "Be brief."), ChatMessage("user", "Say OK.")], schema: todosSchema) == "OK")
        #expect(try await own.complete([ChatMessage("user", "Say OK.")], think: false, maxTokens: 20) == "OK")
        let sent = server.requests.filter { $0.path == "/v1/chat/completions" }
        #expect(sent.count == 2 && sent.allSatisfy { $0.headers["authorization"] == "Bearer made-up" })
        let thinking = sent[0].json, plain = sent[1].json
        #expect(thinking["temperature"] as? Double == 0.6 && thinking["top_p"] as? Double == 0.95 && thinking["top_k"] as? Int == 20)
        #expect(thinking["presence_penalty"] as? Double == 1.5 && thinking["min_p"] as? Int == 0 && thinking["cache_prompt"] as? Bool == true)
        #expect((thinking["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == true)
        #expect(((thinking["response_format"] as? [String: Any])?["json_schema"] as? [String: Any])?["schema"] != nil)
        // The schema arrives as it's written, its fields in their order: the model fills them in that order.
        #expect(String(decoding: sent[0].body, as: UTF8.self).contains("\"schema\":" + todosSchema))
        #expect(thinking["max_tokens"] as? Int == 8_192 && sent[0].messages.system == "Be brief.")
        #expect(plain["temperature"] as? Double == 0.7 && plain["top_p"] as? Double == 0.8 && plain["max_tokens"] as? Int == 20)
        #expect((plain["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == false && plain["response_format"] == nil)
        // Qwen3.5 and Qwen3.6 run hotter with reasoning on, and the same as Qwen3 with it off.
        let newer = try #require(LocalModels.find("qwen3.6-35b-a3b"))
        let next = LocalChat(baseUrl: server.address + "/v1", model: newer.id, key: "made-up", sampling: (newer.thinking, newer.direct))
        _ = try await next.complete([ChatMessage("user", "Say OK.")], think: true)
        _ = try await next.complete([ChatMessage("user", "Say OK.")], think: false)
        let (hot, cool) = (server.requests[server.requests.count - 2].json, server.requests[server.requests.count - 1].json)
        #expect(hot["temperature"] as? Double == 1.0 && hot["top_p"] as? Double == 0.95 && hot["presence_penalty"] as? Double == 1.5)
        #expect(cool["temperature"] as? Double == 0.7 && cool["top_p"] as? Double == 0.8 && cool["presence_penalty"] as? Double == 1.5)
        // Gemma 4 samples the same either way, from more of the likeliest tokens and with no penalty.
        let gemma = try #require(LocalModels.find("gemma-4-26b-a4b"))
        let google = LocalChat(baseUrl: server.address + "/v1", model: gemma.id, key: "made-up", sampling: (gemma.thinking, gemma.direct))
        _ = try await google.complete([ChatMessage("user", "Say OK.")], think: true)
        _ = try await google.complete([ChatMessage("user", "Say OK.")], think: false)
        for sent in server.requests.suffix(2).map(\.json) {
            #expect(sent["temperature"] as? Double == 1.0 && sent["top_p"] as? Double == 0.95 && sent["top_k"] as? Int == 64)
            #expect(sent["presence_penalty"] as? Double == 0 && sent["min_p"] as? Int == 0)
        }
        #expect(server.requests.suffix(2).map { ($0.json["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool } == [true, false])
        // Qwen4 has no presence penalty with reasoning on (its model card).
        let qwen4 = try #require(LocalModels.find("qwen4-35b-a3b"))
        let four = LocalChat(baseUrl: server.address + "/v1", model: qwen4.id, key: "made-up", sampling: (qwen4.thinking, qwen4.direct))
        _ = try await four.complete([ChatMessage("user", "Say OK.")], think: true)
        _ = try await four.complete([ChatMessage("user", "Say OK.")], think: false)
        let (on, off) = (server.requests[server.requests.count - 2].json, server.requests[server.requests.count - 1].json)
        #expect(on["temperature"] as? Double == 1.0 && on["top_p"] as? Double == 0.95 && on["top_k"] as? Int == 20 && on["presence_penalty"] as? Double == 0)
        #expect(off["temperature"] as? Double == 0.7 && off["top_p"] as? Double == 0.8 && off["top_k"] as? Int == 20 && off["presence_penalty"] as? Double == 1.5)
        #expect([on, off].map { ($0["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool } == [true, false])

        // A server of your own gets no key, no switch it may not know, and none of Qwen's sampling:
        // it keeps its own. The room for the reply and the shape it must fit still go.
        let yours = try await withModel(server.config.llm, tokens: 100) { chat, context in
            #expect(context == LocalModels.nativeContext)
            return try await chat.complete([ChatMessage("user", "Say OK.")])
        }
        #expect(yours == "OK" && server.requests.last?.headers["authorization"] == nil && server.requests.last?.json["chat_template_kwargs"] == nil)
        let mine = LocalChat(baseUrl: server.address + "/v1", model: "stand-in")
        _ = try await mine.complete([ChatMessage("user", "Say OK.")], schema: todosSchema, think: true)
        _ = try await mine.complete([ChatMessage("user", "Say OK.")], think: false, maxTokens: 20)
        let ownSent = server.requests.suffix(2)
        #expect(ownSent.allSatisfy { $0.leavesSampling } && ownSent.first?.json["max_tokens"] as? Int == 8_192 && ownSent.last?.json["max_tokens"] as? Int == 20)
        #expect(String(decoding: ownSent.first!.body, as: UTF8.self).contains("\"schema\":" + todosSchema) && ownSent.last?.json["response_format"] == nil)

        // A reply that's all reasoning, cut off before the answer, is an error rather than an empty summary.
        let cut = try await StandIn { _ in
            StandIn.Response(body: Data(#"{"choices":[{"message":{"content":""},"finish_reason":"length"}]}"#.utf8))
        }
        await #expect(throws: ModelOutOfRoom()) {
            _ = try await LocalChat(baseUrl: cut.address + "/v1", model: "m").complete([ChatMessage("user", "Hello")])
        }
    }

    /// A reply cut off part way is out of room too, not a finished one: a summary that stops
    /// mid-sentence isn't saved as if it were whole. Reasoning left in the reply and never closed is
    /// all there was, so there's no reply.
    @Test func cutOffReplies() async throws {
        let partWay = try await StandIn { _ in
            StandIn.Response(body: Data(#"{"choices":[{"message":{"content":"Decisions:\n\n- Jane will send the"},"finish_reason":"length"}]}"#.utf8))
        }
        await #expect(throws: ModelOutOfRoom(reply: "Decisions:\n\n- Jane will send the")) {
            _ = try await LocalChat(baseUrl: partWay.address + "/v1", model: "m").complete([ChatMessage("user", "Hello")])
        }
        let unclosed = try await StandIn { _ in
            StandIn.Response(body: Data(#"{"choices":[{"message":{"content":"<think>\nThe user wants a summary. First"},"finish_reason":"length"}]}"#.utf8))
        }
        await #expect(throws: ModelOutOfRoom()) {
            _ = try await LocalChat(baseUrl: unclosed.address + "/v1", model: "m").complete([ChatMessage("user", "Hello")])
        }

        #expect(withoutReasoning("<think>\nThe user wants a summary.\nFirst, the") == "")
        #expect(withoutReasoning("<think>\nLet me see.\n</think>\n\nOK") == "OK")
        #expect(withoutReasoning("OK, and <think> isn’t reasoning here") == "OK, and <think> isn’t reasoning here")
    }

    /// A server of your own is told whether to reason only in the way you've said it takes: Ollama's
    /// reasoning_effort, or llama.cpp's enable_thinking. Left to the server, neither is sent.
    @Test func ownServerReasoningControl() async throws {
        let server = try await StandIn.model { _ in "OK" }
        func sent(_ control: LlmConfig.ReasoningControl?, think: Bool) async throws -> [String: Any] {
            var own = server.config.llm.own
            own.reasoningControl = control
            _ = try await LocalChat(own: own).complete([ChatMessage("user", "Say OK.")], think: think)
            return try #require(server.requests.last).json
        }
        let ollamaOn = try await sent(.ollama, think: true), ollamaOff = try await sent(.ollama, think: false)
        #expect(ollamaOn["reasoning_effort"] as? String == "medium" && ollamaOff["reasoning_effort"] as? String == "none")
        #expect(ollamaOn["chat_template_kwargs"] == nil && ollamaOff["chat_template_kwargs"] == nil)
        let llamaOn = try await sent(.llamaCpp, think: true), llamaOff = try await sent(.llamaCpp, think: false)
        #expect((llamaOn["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == true && llamaOn["reasoning_effort"] == nil)
        #expect((llamaOff["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == false)
        for think in [true, false] {
            let left = try await sent(nil, think: think)
            #expect(left["reasoning_effort"] == nil && left["chat_template_kwargs"] == nil)
        }
        // Oatcake's own Qwen is told as before, and never in Ollama's way.
        let qwen3 = try #require(LocalModels.find("qwen3-8b"))
        _ = try await LocalChat(baseUrl: server.address + "/v1", model: "qwen3-8b", key: "made-up", sampling: (qwen3.thinking, qwen3.direct)).complete([ChatMessage("user", "Say OK.")], think: false)
        let qwen = try #require(server.requests.last).json
        #expect((qwen["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == false && qwen["reasoning_effort"] == nil)

        // Settings: read on its own, and a value Oatcake doesn't know leaves it to the server.
        var llm = server.config.llm
        llm.own.reasoningControl = .llamaCpp
        #expect(try JSONDecoder().decode(LlmConfig.self, from: JSONEncoder().encode(llm)).own.reasoningControl == .llamaCpp)
        let unknown = try JSONDecoder().decode(LlmConfig.self, from: Data(#"{"model":"own","own":{"baseUrl":"http://localhost:11434/v1","model":"gemma4","reasoningControl":"lmstudio"}}"#.utf8))
        #expect(unknown.own.reasoningControl == nil && unknown.own.model == "gemma4")
    }

    /// Ollama answers a request to reason, sent to a model that can't, with a 400 (its words, from
    /// server/routes.go). Oatcake asks once more without reasoning_effort instead of failing the task.
    @Test func ollamaModelThatCantReason() async throws {
        let server = try await StandIn { request in
            request.json["reasoning_effort"] as? String == "medium"
                ? StandIn.Response(status: 400, body: Data(#"{"error":"\"llama3.2\" does not support thinking"}"#.utf8))
                : .chat("OK")
        }
        var own = server.config.llm.own
        own.reasoningControl = .ollama
        #expect(try await LocalChat(own: own).complete([ChatMessage("user", "Say OK.")], think: true) == "OK")
        #expect(server.requests.count == 2 && server.requests[1].json["reasoning_effort"] == nil)
        // Turning reasoning off ("none") is never refused, so it's sent once as it is.
        #expect(try await LocalChat(own: own).complete([ChatMessage("user", "Say OK.")], think: false) == "OK")
        #expect(server.requests.count == 3 && server.requests[2].json["reasoning_effort"] as? String == "none")
        // Any other refusal is still an error.
        let other = try await StandIn { _ in StandIn.Response(status: 400, body: Data(#"{"error":"model not found"}"#.utf8)) }
        var missing = other.config.llm.own
        missing.reasoningControl = .ollama
        await #expect(throws: OatcakeError.self) {
            try await LocalChat(own: missing).complete([ChatMessage("user", "Say OK.")], think: true)
        }
        #expect(other.requests.count == 1)
    }

    /// A model's file is carried on from where an earlier download stopped, and only kept when it's
    /// the file that was expected.
    @Test func downloads() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-download-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 / 7) })
        let server = try await StandIn { request in
            guard let range = request.headers["range"], let from = Int(range.replacingOccurrences(of: "bytes=", with: "").dropLast()) else {
                return StandIn.Response(body: content)
            }
            return StandIn.Response(status: 206, headers: ["Content-Range": "bytes \(from)-\(content.count - 1)/\(content.count)"], body: content[from...])
        }
        func model(sha256: String) -> LocalModel {
            testModel(url: server.address + "/test.gguf", sha256: sha256, bytes: Int64(content.count))
        }
        let good = model(sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined())
        let file = dir.appendingPathComponent("test.gguf"), part = file.appendingPathExtension("part")

        // The first third is here already: only the rest is asked for.
        try content[..<100_000].write(to: part)
        // Without room for the rest and a gigabyte to spare, it says so and asks for nothing.
        do {
            try await ModelDownload.fetch(good, to: file, available: 150_000) { _ in }
            Issue.record("downloaded without room")
        } catch {
            #expect(error.localizedDescription.contains("isn’t room") && server.requests.isEmpty)
        }
        try await ModelDownload.fetch(good, to: file) { _ in }
        #expect(try Data(contentsOf: file) == content && !FileManager.default.fileExists(atPath: part.path))
        #expect(server.requests.count == 1 && server.requests[0].headers["range"] == "bytes=100000-")
        // It was checked as it arrived, so it isn't read again when it's first started.
        #expect(FileManager.default.fileExists(atPath: file.appendingPathExtension("checked").path))
        // It's here now: nothing is fetched.
        try await ModelDownload.fetch(good, to: file) { _ in }
        #expect(server.requests.count == 1)

        // From nothing, and a file that isn't the one expected is thrown away.
        try FileManager.default.removeItem(at: file)
        await #expect(throws: ModelDownloadMismatch(title: "Test model")) { try await ModelDownload.fetch(model(sha256: String(repeating: "0", count: 64)), to: file) { _ in } }
        #expect(!FileManager.default.fileExists(atPath: file.path) && !FileManager.default.fileExists(atPath: part.path))
        #expect(server.requests.last?.headers["range"] == nil)

        // Stopped before it began: it ends, and nothing is asked for.
        let asked = server.requests.count
        let stopped = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await ModelDownload.fetch(good, to: file) { _ in }
        }
        await #expect(throws: CancellationError.self) { try await stopped.value }
        #expect(server.requests.count == asked)
    }

    /// A download whose connection drops part-way is tried again by itself, and carries on; one that
    /// came down whole but isn't the file expected isn't, and says so. Each attempt here is a
    /// stand-in for a transfer, saying how far it got as ModelDownload does: a thousand times at
    /// most, so the last it says of a file that came down whole can be just short of the end.
    @Test func onlyADroppedDownloadIsTriedAgain() async throws {
        let attempts = Locked(0)
        let alongTo = { (end: Double, reached: (Double) -> Void) in
            for step in stride(from: 0.0004, through: end, by: 0.001) { reached(min(0.999, step)) }
        }
        await #expect(throws: ModelDownloadMismatch(title: "Test model")) {
            try await ModelDownload.tryingAgain(after: [.zero, .zero, .zero]) { reached in
                attempts.value += 1
                alongTo(0.9984, reached)
                throw ModelDownloadMismatch(title: "Test model")
            }
        }
        #expect(attempts.value == 1)

        // Dropped part-way, then whole.
        attempts.value = 0
        try await ModelDownload.tryingAgain(after: [.zero, .zero, .zero]) { reached in
            attempts.value += 1
            alongTo(attempts.value == 1 ? 0.4 : 1, reached)
            if attempts.value == 1 { throw OatcakeError("The download of Test model stopped early. It carries on from where it got to when you try again.") }
        }
        #expect(attempts.value == 2)

        // Dropped every time: tried as often as there are waits, then it says why.
        attempts.value = 0
        await #expect(throws: OatcakeError.self) {
            try await ModelDownload.tryingAgain(after: [.zero, .zero]) { reached in
                attempts.value += 1
                alongTo(0.4, reached)
                throw OatcakeError("The download of Test model stopped early.")
            }
        }
        #expect(attempts.value == 3)
    }

    /// A connection that drops part-way and stays down for longer than the first wait: the attempts
    /// after it get nothing at all, and it's tried again after every wait all the same. One that
    /// never got going (here a refusal from the server) isn't tried again.
    @Test func anOutageIsTriedThroughEveryWait() async throws {
        let attempts = Locked(0)
        let offline = OatcakeError("The download of Test model stopped: The Internet connection appears to be offline. It carries on from where it got to when you try again.")
        await #expect(throws: offline) {
            try await ModelDownload.tryingAgain(after: [.zero, .zero, .zero]) { reached in
                attempts.value += 1
                if attempts.value == 1 { reached(0.4) }
                throw offline
            }
        }
        #expect(attempts.value == 4)

        // Back before the waits run out: it carries on, and comes down whole.
        attempts.value = 0
        try await ModelDownload.tryingAgain(after: [.zero, .zero, .zero]) { reached in
            attempts.value += 1
            if attempts.value == 1 { reached(0.4) }
            if attempts.value < 3 { throw offline }
            reached(0.999)
        }
        #expect(attempts.value == 3)

        attempts.value = 0
        await #expect(throws: OatcakeError.self) {
            try await ModelDownload.tryingAgain(after: [.zero, .zero, .zero]) { _ in
                attempts.value += 1
                throw OatcakeError("The download of Test model failed (HTTP 404).")
            }
        }
        #expect(attempts.value == 1)
    }

    /// A download that came down whole but wasn't the file expected isn't fetched again by each job
    /// that needs the model after it, only when someone asks for it again: here three jobs need it,
    /// and only the first fetches it. Each is told why it isn't here.
    @Test func aMismatchedDownloadWaitsToBeAskedForAgain() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-mismatch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ $0 / 5) })
        let server = try await StandIn { _ in StandIn.Response(body: content) }
        // Its own name: what's remembered lasts as long as the process, and other tests download "test".
        let model = testModel(url: server.address + "/test.gguf", sha256: String(repeating: "0", count: 64), bytes: Int64(content.count),
                              id: "mismatch-\(UUID().uuidString)")
        let file = dir.appendingPathComponent("test.gguf")
        let ollama = OllamaModels(directory: dir, notes: dir)
        func job(asked: Bool = false) async throws {
            try await ModelDownload.fetchTryingAgain(model, asked: asked, after: [.zero, .zero, .zero]) { reached in
                try await ModelDownload.fetch(model, to: file, available: .max, ollama: ollama) { reached($0) }
            }
        }
        for _ in 0..<3 {
            await #expect(throws: ModelDownloadMismatch(title: "Test model")) { try await job() }
        }
        #expect(server.requests.count == 1)
        // Asked for again (Settings › Models), it's fetched again, and the jobs after that are told why again.
        await #expect(throws: ModelDownloadMismatch(title: "Test model")) { try await job(asked: true) }
        await #expect(throws: ModelDownloadMismatch(title: "Test model")) { try await job() }
        #expect(server.requests.count == 2)
    }

    /// A model in several files is fetched file by file, each checked against its own SHA-256, with
    /// one figure for how far the whole model has got. It counts as downloaded only once every file
    /// is here, a file that changed is the only one thrown away and fetched again, and Ollama's store,
    /// which keeps a model as one file, is never used for it.
    @Test func modelInSeveralFiles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-parts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let contents = ["first": Data("first part".utf8), "second": Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ $0 / 3) }),
                        "draft": Data("prediction layer".utf8)]
        let server = try await StandIn { request in
            guard let content = contents[String(request.path.dropFirst().dropLast(".gguf".count))] else { return StandIn.Response(status: 404) }
            guard let range = request.headers["range"], let from = Int(range.replacingOccurrences(of: "bytes=", with: "").dropLast()) else {
                return StandIn.Response(body: content)
            }
            return StandIn.Response(status: 206, headers: ["Content-Range": "bytes \(from)-\(content.count - 1)/\(content.count)"], body: content[from...])
        }
        func file(_ name: String) -> ModelFile {
            ModelFile(name: name + ".gguf", url: server.address + "/" + name + ".gguf", sha256: sha256(contents[name]!), bytes: Int64(contents[name]!.count))
        }
        let first = file("first")
        let model = testModel(url: first.url, sha256: first.sha256, bytes: first.bytes, file: first.name, parts: [file("second")], mtp: file("draft"))
        let place = { (name: String) in dir.appendingPathComponent(name + ".gguf") }
        #expect(!model.isOneFile)

        // Half the second file is here already: only the rest of it is asked for.
        try contents["second"]![..<100_000].write(to: place("second").appendingPathExtension("part"))
        #expect(LocalModels.hasPartialDownload(model, in: dir) && !LocalModels.isDownloaded(model, in: dir))
        let seen = Locked<[Double]>([])
        try await ModelDownload.fetch(model, to: place("first"), available: .max, ollama: OllamaModels(directory: dir, notes: dir)) { seen.value.append($0) }
        for name in ["first", "second", "draft"] {
            #expect(try Data(contentsOf: place(name)) == contents[name]!, "\(name)")
            #expect(FileManager.default.fileExists(atPath: place(name).appendingPathExtension("checked").path), "\(name)")
        }
        #expect(server.requests.map(\.path) == ["/first.gguf", "/second.gguf", "/draft.gguf"] && server.requests[1].headers["range"] == "bytes=100000-")
        #expect(LocalModels.isDownloaded(model, in: dir) && !LocalModels.hasPartialDownload(model, in: dir))
        // How far it's got is the whole model's: it only goes up, and ends at 1.
        #expect(seen.value.last == 1 && zip(seen.value, seen.value.dropFirst()).allSatisfy { $0 <= $1 })
        try LocalModels.verify(model, in: dir)

        // The prediction layer changed: it alone is thrown away when the model is next started, and
        // only it is fetched again.
        try Data(repeating: 0, count: contents["draft"]!.count).write(to: place("draft"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: place("draft").path)
        #expect(throws: OatcakeError.self) { try LocalModels.verify(model, in: dir) }
        #expect(!FileManager.default.fileExists(atPath: place("draft").path) && !LocalModels.isDownloaded(model, in: dir))
        #expect(FileManager.default.fileExists(atPath: place("first").path) && FileManager.default.fileExists(atPath: place("second").path))
        try await ModelDownload.fetch(model, to: place("first"), available: .max, ollama: OllamaModels(directory: dir, notes: dir)) { _ in }
        #expect(server.requests.count == 4 && server.requests[3].path == "/draft.gguf" && LocalModels.isDownloaded(model, in: dir))

        // Removing it removes every file and what was noted about them.
        LocalModels.remove(model, in: dir)
        for name in ["first", "second", "draft"] {
            #expect(!FileManager.default.fileExists(atPath: place(name).path) && !FileManager.default.fileExists(atPath: place(name).appendingPathExtension("checked").path))
        }

        // Ollama's copy of its first file isn't the model.
        let ollama = dir.appendingPathComponent("ollama")
        try FileManager.default.createDirectory(at: ollama.appendingPathComponent("blobs"), withIntermediateDirectories: true)
        try contents["first"]!.write(to: ollama.appendingPathComponent("blobs/sha256-\(first.sha256)"))
        let store = OllamaModels(directory: ollama, notes: dir)
        #expect(!store.hasCandidate(model))
        #expect(await store.verifiedFile(model) == nil)
    }

    @Test func onlyAnExactOllamaBlobSkipsTheDownload() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-ollama-unit-\(UUID().uuidString)")
        let blobs = dir.appendingPathComponent("blobs")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = OllamaModels(directory: dir, notes: dir.appendingPathComponent("notes"))
        let content = Data("exact model".utf8)
        let server = try await StandIn { _ in StandIn.Response(body: content) }
        let model = testModel(url: server.address + "/test.gguf",
                              sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined(),
                              bytes: Int64(content.count))
        let blob = blobs.appendingPathComponent("sha256-\(model.sha256)")
        let owned = LocalModels.file(model, in: dir.appendingPathComponent("oatcake"))
        let partial = blob.appendingPathExtension("partial")
        try content.write(to: partial)
        #expect(await store.verifiedFile(model) == nil)

        try content.write(to: blob)
        #expect(await store.verifiedFile(model) == blob)
        try await ModelDownload.fetch(model, to: owned, available: 0, ollama: store) { _ in }
        #expect(server.requests.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: owned.deletingLastPathComponent().path))
        let ownDirectory = owned.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: ownDirectory, withIntermediateDirectories: true)
        try Data("unfinished".utf8).write(to: owned.appendingPathExtension("part"))
        LocalModels.removePartialDownload(model, in: ownDirectory)
        #expect(!LocalModels.hasPartialDownload(model, in: ownDirectory))
        #expect(try Data(contentsOf: blob) == content)

        let before = try #require(try FileManager.default.attributesOfItem(atPath: blob.path)[.modificationDate] as? Date)
        let other = Data(repeating: 1, count: content.count)
        try other.write(to: blob, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: before], ofItemAtPath: blob.path)
        #expect(store.hasCandidate(model))
        #expect(await store.verifiedFile(model) == nil)
        try await ModelDownload.fetch(model, to: owned, available: .max, ollama: store) { _ in }
        #expect(server.requests.count == 1)
        #expect(try Data(contentsOf: owned) == content)
        #expect(try Data(contentsOf: blob) == other)

        try FileManager.default.removeItem(at: blob)
        #expect(await store.verifiedFile(model) == nil)
        try FileManager.default.createSymbolicLink(at: blob, withDestinationURL: partial)
        #expect(!store.hasCandidate(model))
        #expect(await store.verifiedFile(model) == nil)
        try FileManager.default.removeItem(at: blob)
        try content.write(to: blob)
        #expect(await store.verifiedFile(model) == blob)
        LocalModels.removePartialDownload(model, in: ownDirectory)
        #expect(try Data(contentsOf: owned) == content)
    }

    @Test func cancelledOllamaStartupIsNotReportedAsMissing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-ollama-cancel-\(UUID().uuidString)")
        let blobs = dir.appendingPathComponent("blobs")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = Data("shared model".utf8)
        let digest = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        let model = testModel(url: "https://example.com/test.gguf", sha256: digest, bytes: Int64(content.count))
        let store = OllamaModels(directory: dir, notes: dir.appendingPathComponent("notes"))
        let blob = blobs.appendingPathComponent("sha256-\(digest)")
        try content.write(to: blob)
        let stopped = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await store.fileForStartup(model)
        }
        await #expect(throws: CancellationError.self) { _ = try await stopped.value }
        #expect(try await store.fileForStartup(model) == blob)
        try FileManager.default.removeItem(at: blob)
        await #expect(throws: OatcakeError(modelNotDownloadedMessage)) { _ = try await store.fileForStartup(model) }
    }

    enum OllamaArrival: CaseIterable, Sendable {
        case successfulTransfer, failedTransfer, lockedPartial, noMatch
    }

    /// Ollama gets the same file while Oatcake's download is under way. A transfer that failed falls
    /// back on Ollama's copy; one that finished is kept, since Ollama's can be removed at any time.
    @Test(arguments: OllamaArrival.allCases)
    func ollamaBlobArrivingDuringDownload(arrival: OllamaArrival) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-ollama-race-\(UUID().uuidString)")
        let blobs = dir.appendingPathComponent("blobs")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = Data("the model on both servers".utf8)
        let digest = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        let blob = blobs.appendingPathComponent("sha256-\(digest)")
        let remote = try await StandIn { _ in
            // Publish only after Oatcake has decided to start the transfer.
            if arrival != .noMatch {
                do { try content.write(to: blob, options: .atomic) }
                catch { return StandIn.Response(status: 500) }
            }
            return arrival == .successfulTransfer ? StandIn.Response(body: content) : StandIn.Response(status: 503)
        }
        let model = testModel(url: remote.address + "/test.gguf", sha256: digest, bytes: Int64(content.count))
        let ownDirectory = dir.appendingPathComponent("oatcake")
        let owned = LocalModels.file(model, in: ownDirectory)
        let partial = owned.appendingPathExtension("part")
        let partialBytes = Data(content.prefix(4))
        if arrival != .successfulTransfer {
            try FileManager.default.createDirectory(at: ownDirectory, withIntermediateDirectories: true)
            try partialBytes.write(to: partial)
        }
        if arrival == .lockedPartial {
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: partial.path)
        }
        defer {
            if arrival == .lockedPartial {
                try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: partial.path)
            }
        }
        let store = OllamaModels(directory: dir, notes: ownDirectory)
        if arrival == .noMatch {
            await #expect(throws: OatcakeError("The download of Test model failed (HTTP 503).")) {
                try await ModelDownload.fetch(model, to: owned, available: .max, ollama: store) { _ in }
            }
        } else {
            try await ModelDownload.fetch(model, to: owned, available: .max, ollama: store) { _ in }
            #expect(try Data(contentsOf: blob) == content)
        }
        #expect(remote.requests.count == 1)
        if arrival == .successfulTransfer {
            #expect(try Data(contentsOf: owned) == content)
        } else {
            #expect(!FileManager.default.fileExists(atPath: owned.path))
        }
        if arrival == .lockedPartial || arrival == .noMatch {
            #expect(try Data(contentsOf: partial) == partialBytes)
        } else {
            #expect(!LocalModels.hasPartialDownload(model, in: ownDirectory))
        }
    }

    /// What a check of Ollama's copy found is noted in Oatcake's own folder, so starting again doesn't
    /// read gigabytes again. A file that has changed in any way is read again.
    @Test func ollamaCheckIsNotedUntilTheFileChanges() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-ollama-note-\(UUID().uuidString)")
        let ollama = dir.appendingPathComponent("ollama"), blobs = ollama.appendingPathComponent("blobs")
        let notes = dir.appendingPathComponent("oatcake")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = Data("a model Ollama has".utf8)
        let model = testModel(url: "https://example.com/test.gguf", sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined(),
                              bytes: Int64(content.count))
        let blob = blobs.appendingPathComponent("sha256-\(model.sha256)")
        try content.write(to: blob)
        let reads = Reads()
        // A new store each time is Oatcake started again: it knows only what was noted.
        let store = { OllamaModels(directory: ollama, notes: notes) { reads.add(); return try ModelDownload.sha256(of: $0, stopped: $1) } }

        let first = store()
        #expect(await first.verifiedFile(model) == blob)
        #expect(await first.verifiedFile(model) == blob)
        #expect(await store().verifiedFile(model) == blob)
        #expect(reads.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: notes.path) == ["test.gguf.ollama-checked"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: ollama.path) == ["blobs"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: blobs.path) == [blob.lastPathComponent])

        // Another modification date: read again.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000)], ofItemAtPath: blob.path)
        #expect(await store().verifiedFile(model) == blob)
        #expect(reads.count == 2)

        // Other bytes of the same size, in a new file: read again, and that they don't match is noted too.
        try Data(repeating: 1, count: content.count).write(to: blob, options: .atomic)
        #expect(await store().verifiedFile(model) == nil)
        #expect(await store().verifiedFile(model) == nil)
        #expect(reads.count == 3)

        // A read that fails isn't tried again at once (Settings looks every two seconds), only once
        // the file changes.
        let failing = OllamaModels(directory: ollama, notes: notes) { _, _ in
            reads.add()
            throw CocoaError(.fileReadUnknown)
        }
        try content.write(to: blob, options: .atomic)
        #expect(await failing.verifiedFile(model) == nil)
        #expect(await failing.verifiedFile(model) == nil)
        #expect(reads.count == 4)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_060)], ofItemAtPath: blob.path)
        #expect(await failing.verifiedFile(model) == nil)
        #expect(reads.count == 5)
        #expect(await store().verifiedFile(model) == blob)
    }

    /// One read of Ollama's copy at a time, however many ask: a second asker waits for the read under
    /// way rather than starting another, someone asking about another model isn't held up by it, and
    /// one asker going away (a screen that's closed) doesn't stop it for the others. Once nobody is
    /// waiting for it, it's stopped, and the next asker reads the file afresh. The reads are a stand-in
    /// that holds until the test lets it go, and counts how often it starts and how often it's stopped.
    @Test func ollamaReadIsSharedByEveryoneWhoAsks() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-ollama-shared-\(UUID().uuidString)")
        let ollama = dir.appendingPathComponent("ollama"), blobs = ollama.appendingPathComponent("blobs")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = Data("a model Ollama has".utf8)
        let model = testModel(url: "https://example.com/test.gguf", sha256: sha256(content), bytes: Int64(content.count))
        let other = testModel(url: "https://example.com/other.gguf", sha256: sha256(Data("another".utf8)), bytes: 7, file: "other.gguf")
        let blob = blobs.appendingPathComponent("sha256-\(model.sha256)")
        try content.write(to: blob)
        let starts = Locked(0), stops = Locked(0)
        /// A store whose reads hold until `gate` opens (or a minute passes, so nothing waits for ever).
        /// The times below are well inside that minute, not a second or two: on a build machine with
        /// three cores, tests beside this one have kept every thread Swift's tasks run on busy for a
        /// quarter of a minute, and nothing here moved meanwhile.
        func store(_ notes: String, gate: Locked<Bool>) -> OllamaModels {
            let giveUp = Date().addingTimeInterval(60)
            return OllamaModels(directory: ollama, notes: dir.appendingPathComponent(notes)) { file, stopped in
                starts.value += 1
                while !gate.value, Date() < giveUp {
                    if stopped() {
                        stops.value += 1
                        throw CancellationError()
                    }
                    usleep(2_000)
                }
                return try ModelDownload.sha256(of: file, stopped: stopped)
            }
        }
        func until(_ condition: @autoclosure () -> Bool) async {
            let giveUp = Date().addingTimeInterval(60)
            while !condition(), Date() < giveUp { try? await Task.sleep(for: .milliseconds(5)) }
        }

        let gate = Locked(false), shared = store("first", gate: gate)
        let first = Task { await shared.verifiedFile(model) }
        await until(starts.value == 1)
        let second = Task { await shared.verifiedFile(model) }
        try await Task.sleep(for: .milliseconds(50))
        // Asking about another model isn't held up by the read.
        var asked = Date()
        #expect(await shared.verifiedFile(other) == nil)
        #expect(Date().timeIntervalSince(asked) < 30)
        // The first asker goes away: it's told nothing, at once, and the read goes on for the second.
        asked = Date()
        first.cancel()
        #expect(await first.value == nil)
        #expect(Date().timeIntervalSince(asked) < 30)
        gate.value = true
        #expect(await second.value == blob)
        #expect(starts.value == 1 && stops.value == 0)

        // Nobody waiting: the read is stopped, and the next asker starts it again.
        let closed = Locked(false), alone = store("second", gate: closed)
        let lone = Task { await alone.verifiedFile(model) }
        await until(starts.value == 2)
        lone.cancel()
        #expect(await lone.value == nil)
        await until(stops.value == 1)
        #expect(stops.value == 1)
        closed.value = true
        #expect(await alone.verifiedFile(model) == blob)
        #expect(starts.value == 3)
    }

    /// A model can start without a download when Oatcake has its own copy, or Ollama's is the same file.
    @Test func readyWithItsOwnCopyOrOllamasIdenticalOne() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-ollama-ready-\(UUID().uuidString)")
        let blobs = dir.appendingPathComponent("ollama/blobs"), own = dir.appendingPathComponent("oatcake")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = Data("a model to be ready".utf8)
        let model = testModel(url: "https://example.com/test.gguf", sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined(),
                              bytes: Int64(content.count))
        let blob = blobs.appendingPathComponent("sha256-\(model.sha256)")
        let store = OllamaModels(directory: dir.appendingPathComponent("ollama"), notes: own)
        #expect(await LocalModels.isReady(model, in: own, ollama: store) == false)

        // Ollama's file has the name, but not the bytes.
        try Data(repeating: 2, count: content.count).write(to: blob)
        #expect(await LocalModels.isReady(model, in: own, ollama: store) == false)
        try content.write(to: blob, options: .atomic)
        #expect(await LocalModels.isReady(model, in: own, ollama: store))
        try FileManager.default.removeItem(at: blob)
        #expect(await LocalModels.isReady(model, in: own, ollama: store) == false)

        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try content.write(to: LocalModels.file(model, in: own))
        #expect(await LocalModels.isReady(model, in: own, ollama: store))
    }

    /// Opt in with an isolated Ollama store containing the exact pinned Qwen3 4B GGUF, and
    /// OATCAKE_LLAMA_DIR naming a folder with a llama.cpp build. The server is handed to
    /// `ModelServer` here: the test runner is signed with a certificate, so it doesn't read that
    /// variable itself.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OATCAKE_TEST_OLLAMA_REUSE"] == "1"))
    func realOllamaModelReuse() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-ollama-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try #require(LocalModels.find("qwen3-4b"))
        let file = LocalModels.file(model, in: dir)
        // Its note goes in this test's folder, not Oatcake's own.
        let ollama = OllamaModels(directory: OllamaModels.defaultDirectory, notes: dir)
        // Force any attempt to download a second copy to fail before contacting the network.
        try await ModelDownload.fetch(model, to: file, available: 0, ollama: ollama) { _ in }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(!LocalModels.hasPartialDownload(model, in: dir))
        let llama = try #require(ProcessInfo.processInfo.environment["OATCAKE_LLAMA_DIR"], "Set OATCAKE_LLAMA_DIR to a folder holding llama-server.")
        let server = ModelServer(data: dir, models: dir, ollama: ollama, standIn: nil,
                                 program: URL(fileURLWithPath: llama, isDirectory: true).appendingPathComponent("llama-server"))
        do {
            try Data("unfinished".utf8).write(to: file.appendingPathExtension("part"))
            _ = try await server.lease(model, context: LocalModels.context(forTokens: 100))
            LocalModels.removePartialDownload(model, in: dir)
            #expect(!LocalModels.hasPartialDownload(model, in: dir))
            // Given back before the check, which waits its turn for the model.
            await server.release()
            let result = try await checkModel(LlmConfig(model: model.id), server: server)
            await server.stop()
            guard case .replied(let reply) = result else {
                Issue.record("Expected a real reply from the reused model")
                return
            }
            #expect(reply.lowercased().contains("ok"))
        } catch {
            await server.stop()
            throw error
        }
    }

    /// The model's file is read again before it's started only when its size or modification date
    /// has changed since it last passed: reading 5 GB every time would hold up every summary.
    @Test func modelFileCheckedWhenItChanges() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0 &* 13) })
        let model = testModel(url: "https://example.com/test.gguf", sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined(),
                              bytes: Int64(content.count))
        let file = dir.appendingPathComponent("test.gguf"), note = file.appendingPathExtension("checked")
        // A date to a whole second, so it can be put back exactly.
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try content.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        try LocalModels.verify(model, in: dir)
        #expect(FileManager.default.fileExists(atPath: note.path))

        // Other bytes of the same size with the date put back aren't noticed: that's the limit of it.
        var changed = content
        changed[0] ^= 0xff
        try changed.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        try LocalModels.verify(model, in: dir)

        // A new date: it's read again, and a file that doesn't match is thrown away, to be downloaded again.
        try FileManager.default.setAttributes([.modificationDate: date.addingTimeInterval(60)], ofItemAtPath: file.path)
        #expect(throws: OatcakeError.self) { try LocalModels.verify(model, in: dir) }
        #expect(!FileManager.default.fileExists(atPath: file.path) && !FileManager.default.fileExists(atPath: note.path))
    }

    /// A model is read on a thread of its own, not one of the few Swift's tasks share, and still stops
    /// part-way when whoever was waiting for it is cancelled (a download called off, a summary stopped),
    /// as it did when it was read in their task. A file whose read is stopped isn't taken for one
    /// that doesn't match.
    @Test func modelReadOffTaskThreadsStillStops() async throws {
        let started = Locked(false)
        let reading = Task {
            await offTaskThreads(stoppable: { stopped in
                started.value = true
                // Standing in for a read of 20 GB: five seconds at most, unless it's told to stop.
                for _ in 0..<5_000 where !stopped() { usleep(1_000) }
                return stopped()
            })
        }
        while !started.value { try await Task.sleep(for: .milliseconds(5)) }
        reading.cancel()
        #expect(await reading.value)
        // Cancelled before it starts, it stops at once.
        let early = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await offTaskThreads(stoppable: { stopped in stopped() })
        }
        #expect(await early.value)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-stop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = Data("a model".utf8)
        let model = testModel(url: "https://example.com/test.gguf", sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined(),
                              bytes: Int64(content.count))
        try content.write(to: LocalModels.file(model, in: dir))
        #expect(throws: CancellationError.self) { try LocalModels.verify(model, in: dir, stopped: { true }) }
        #expect(FileManager.default.fileExists(atPath: LocalModels.file(model, in: dir).path))
        try LocalModels.verify(model, in: dir, stopped: { false })
    }

    /// A copy signed with a certificate only ever looks for llama.cpp's server inside itself. A
    /// development copy, signed ad hoc, may be pointed at one in another folder.
    @Test func aSignedCopyStartsOnlyItsOwnServer() {
        let resources = URL(fileURLWithPath: "/Applications/Oatcake.app/Contents/Resources", isDirectory: true)
        let inside = resources.appendingPathComponent("llama", isDirectory: true)
        #expect(ModelServer.serverFolders(inside: resources, named: "/tmp/llama", certificateSigned: true).map(\.path) == [inside.path])
        #expect(ModelServer.serverFolders(inside: resources, named: nil, certificateSigned: true).map(\.path) == [inside.path])
        // Its own first, so the folder named from outside is only reached by a copy built without.
        #expect(ModelServer.serverFolders(inside: resources, named: "/tmp/llama", certificateSigned: false).map(\.path) == [inside.path, "/tmp/llama"])
        #expect(ModelServer.serverFolders(inside: nil, named: "/tmp/llama", certificateSigned: true).isEmpty)
    }

    /// Which copies count as signed with a certificate: the system's own programs do, one signed
    /// here ad hoc doesn't, and a file with no signature to read gets the stricter answer.
    @Test func adHocIsToldFromACertificate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-signed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func code(_ url: URL) throws -> SecStaticCode {
            var code: SecStaticCode?
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { throw OatcakeError("No code at \(url.path)") }
            return code
        }
        #expect(ModelServer.signedWithCertificate(try code(URL(fileURLWithPath: "/usr/bin/true"))))

        let adHoc = dir.appendingPathComponent("ad-hoc")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: adHoc)
        try runCapturing("/usr/bin/codesign", ["--force", "--sign", "-", adHoc.path])
        #expect(!ModelServer.signedWithCertificate(try code(adHoc)))

        let unsigned = dir.appendingPathComponent("unsigned")
        try Data("Not a program".utf8).write(to: unsigned)
        #expect(ModelServer.signedWithCertificate(try code(unsigned)))
    }

    /// llama.cpp's server isn't started when anything in the app has been changed, added or taken
    /// away since it was signed. Tried on a small app signed here, ad hoc.
    @Test func appMustBeAsSigned() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-sealed-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        func signedApp() throws -> (app: URL, llama: URL) {
            let app = dir.appendingPathComponent("\(UUID().uuidString).app")
            let llama = app.appendingPathComponent("Contents/Resources/llama")
            try FileManager.default.createDirectory(at: llama, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleIdentifier": "local.oatcake.test", "CFBundleExecutable": "Test", "CFBundlePackageType": "APPL"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
            // Any program will do for one that's never run: the system's own `true`.
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: app.appendingPathComponent("Contents/MacOS/Test"))
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: llama.appendingPathComponent("llama-server"))
            try Data("Made-up licence".utf8).write(to: llama.appendingPathComponent("LICENSE"))
            try runCapturing("/usr/bin/codesign", ["--force", "--sign", "-", llama.appendingPathComponent("llama-server").path])
            try runCapturing("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
            return (app, llama)
        }
        let intact = try signedApp()
        try ModelServer.checkSealed(intact.app)

        let changed = try signedApp()
        try Data("Another licence".utf8).write(to: changed.llama.appendingPathComponent("LICENSE"))
        #expect(throws: OatcakeError.self) { try ModelServer.checkSealed(changed.app) }

        let added = try signedApp()
        try Data("Not a library".utf8).write(to: added.llama.appendingPathComponent("libextra.dylib"))
        #expect(throws: OatcakeError.self) { try ModelServer.checkSealed(added.app) }

        let removed = try signedApp()
        try FileManager.default.removeItem(at: removed.llama.appendingPathComponent("LICENSE"))
        #expect(throws: OatcakeError.self) { try ModelServer.checkSealed(removed.app) }

        // A program put in its place, signed in its own right, isn't the one the app was signed with.
        let replaced = try signedApp()
        let server = replaced.llama.appendingPathComponent("llama-server")
        try FileManager.default.removeItem(at: server)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/false"), to: server)
        try runCapturing("/usr/bin/codesign", ["--force", "--sign", "-", server.path])
        #expect(throws: OatcakeError.self) { try ModelServer.checkSealed(replaced.app) }

        // The other half of the check, that the app on the disk is the copy that's running (an app
        // changed and then signed again as a whole is otherwise whole), can't be tried from here:
        // the copy running is the test runner, not an app this test can sign again. It was tried by
        // hand when written, on a small program that signed itself again on the disk.
    }

    /// llama.cpp's server keeps no copies of earlier prompts: they'd take memory a model isn't given
    /// room for. A window past the model's own is stretched, and only then.
    @Test func serverArguments() throws {
        let model = try #require(LocalModels.find("qwen3-8b"))
        let file = URL(fileURLWithPath: "/models/Qwen3-8B-Q4_K_M.gguf")
        let native = ModelServer.arguments(model, file: file, port: 8080, context: 32_768)
        let stretched = ModelServer.arguments(model, file: file, port: 8080, context: 65_536)
        for arguments in [native, stretched] {
            let cache = try #require(arguments.firstIndex(of: "--cache-ram"))
            #expect(arguments[cache + 1] == "0" && arguments.contains(file.path))
        }
        #expect(!native.contains("--rope-scaling") && stretched.contains("--rope-scaling"))
        // Qwen4 is started with its first file and its multi-token prediction layer from beside it.
        // A model without one has none.
        let qwen4 = try #require(LocalModels.find("qwen4-35b-a3b"))
        let first = URL(fileURLWithPath: "/models/" + qwen4.file)
        let drafted = ModelServer.arguments(qwen4, file: first, port: 8080, context: 32_768)
        let spec = try #require(drafted.firstIndex(of: "--spec-type")), draft = try #require(drafted.firstIndex(of: "--spec-draft-model"))
        #expect(drafted[spec + 1] == "draft-mtp" && drafted[draft + 1] == "/models/mtp-Qwen4-35B-A3B-Q8_0.gguf" && drafted.contains(first.path))
        #expect(!native.contains("--spec-type") && !native.contains("--spec-draft-model"))
    }

    /// The model's server counts as started only once llama.cpp has said it's listening on the
    /// port it was given: before then, whatever answers there may be another program's. The lines
    /// are as the pinned build writes them.
    @Test func startedOnlyWhenLlamaListens() {
        let loaded = "srv  server_run_i: model loaded\n"
        #expect(!ModelServer.saysListening(loaded, port: 54321))
        let listening = loaded + "srv  server_on_li: listening on http://127.0.0.1:54321\n"
        #expect(ModelServer.saysListening(listening, port: 54321))
        // Another port, even one that starts the same, isn't this one.
        #expect(!ModelServer.saysListening(listening, port: 5432) && !ModelServer.saysListening(listening, port: 4321))
        // With llama.cpp's own prefix and timestamp on the line, if they're turned on.
        #expect(ModelServer.saysListening("0.02.153.441 I srv  server_on_li: listening on http://127.0.0.1:54321\n", port: 54321))
        // One that couldn't take the port says so instead.
        #expect(!ModelServer.saysListening("srv         start: couldn't bind HTTP server socket, hostname: 127.0.0.1, port: 54321\n", port: 54321))
    }

    /// A model server of your own that answers with a redirect isn't followed: the transcript would
    /// go to an address that was never checked to be local.
    @Test func redirectsAreNotFollowed() async throws {
        let elsewhere = try await StandIn.model { _ in "OK" }
        let redirecting = try await StandIn { request in
            StandIn.Response(status: 307, headers: ["Location": elsewhere.address + request.path])
        }
        do {
            _ = try await LocalChat(baseUrl: redirecting.address + "/v1", model: "stand-in").complete([ChatMessage("user", "The transcript")])
            Issue.record("followed the redirect")
        } catch {
            #expect(error.localizedDescription.hasPrefix("The model at \(redirecting.address)/v1 returned 307"))
        }
        // Nor is one from Oatcake's own server's /health.
        let qwen3 = try #require(LocalModels.find("qwen3-8b"))
        #expect(await !LocalChat(baseUrl: redirecting.address + "/v1", model: "qwen3-8b", key: "made-up", sampling: (qwen3.thinking, qwen3.direct)).isReady())
        #expect(elsewhere.requests.isEmpty && redirecting.requests.count == 2)
    }

    /// Check it works in Settings › Models. A server of your own whose model reasons first can spend
    /// the check's few tokens on that: it answered, so the check passes. Anything else still fails.
    @Test func checkModelPassesAModelStillReasoning() async throws {
        let replying = try await StandIn.model { _ in "OK" }
        #expect(try await checkModel(replying.config.llm) == .replied("OK"))
        let sent = try #require(replying.requests.last?.json)
        #expect(sent["max_tokens"] as? Int == 20)

        let reasoning = try await StandIn { _ in
            StandIn.Response(body: Data(#"{"choices":[{"message":{"content":"","reasoning_content":"The user wants"},"finish_reason":"length"}]}"#.utf8))
        }
        #expect(try await checkModel(reasoning.config.llm) == .stillReasoning)
        // One that simply says more than the check has room for has replied: only summaries and the
        // like need a reply that's whole.
        let wordy = try await StandIn { _ in
            StandIn.Response(body: Data(#"{"choices":[{"message":{"content":"OK, here I am and ready to"},"finish_reason":"length"}]}"#.utf8))
        }
        #expect(try await checkModel(wordy.config.llm) == .replied("OK, here I am and ready to"))

        // An empty reply that wasn't cut off, or an error from the server, isn't working.
        let empty = try await StandIn { _ in
            StandIn.Response(body: Data(#"{"choices":[{"message":{"content":""},"finish_reason":"stop"}]}"#.utf8))
        }
        await #expect(throws: OatcakeError("The model gave an empty reply.")) { _ = try await checkModel(empty.config.llm) }
        let failing = try await StandIn { _ in StandIn.Response(status: 404, body: Data(#"{"error":"model not found"}"#.utf8)) }
        await #expect(throws: OatcakeError.self) { _ = try await checkModel(failing.config.llm) }
    }
}

/// How many times a test's Ollama store has read a file through.
private final class Reads: @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0
    var count: Int { lock.withLock { reads } }
    func add() { lock.withLock { reads += 1 } }
}

/// A made-up model file for the download and checksum tests, otherwise like Qwen3 4B.
private func testModel(url: String, sha256: String, bytes: Int64, file: String = "test.gguf",
                       parts: [ModelFile] = [], mtp: ModelFile? = nil, id: String = "test") -> LocalModel {
    let like = LocalModels.find("qwen3-4b")!
    return LocalModel(id: id, title: "Test model", detail: "", file: file, url: url, sha256: sha256, bytes: bytes,
                      baseMemory: 1, memoryPerThousandTokens: 0.1, nativeContext: like.nativeContext, thinking: like.thinking,
                      direct: like.direct, replyTokens: like.replyTokens, legacy: false, reasoning: like.reasoning, parts: parts, mtp: mtp)
}

private func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
