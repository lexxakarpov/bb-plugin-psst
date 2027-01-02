import Foundation
import PsstCore

// Checks for the pure logic. Command Line Tools ship no XCTest, so this is a plain program.
var failures = 0
func expect<T: Equatable>(_ got: T, _ want: T, _ what: String) {
    if got == want { return }
    failures += 1
    print("FAIL \(what)\n     got  \(got)\n     want \(want)")
}

/// Speaks or keeps silent for so many tenths of a second.
func hear(_ recording: inout Recording, _ tenths: Int, _ loudness: Loudness = .voice, loud: Int16 = 0) {
    let sound = [Int16](repeating: loud, count: Recording.rate / 10).withUnsafeBytes { Data($0) }
    for _ in 0..<tenths { recording.hear(sound, loudness) }
}
func seconds(_ request: Recording.Request?) -> Double? { request.map { Double($0.sound.count) / Double(Recording.second) } }

var spoken = Recording()
expect(spoken.settled, true, "nothing said")
hear(&spoken, 3)
expect(seconds(spoken.next()), nil, "too short to be read")
hear(&spoken, 3)
let first = spoken.next()!
expect(seconds(first), 0.6, "the sound so far")
hear(&spoken, 3)
expect(seconds(spoken.next()), nil, "not so often")
spoken.answer(first, "build")
expect([spoken.text, "\(spoken.settled)"], ["build", "false"], "the first words")
let second = spoken.next()!
expect(seconds(second), 0.9, "all of it again")
hear(&spoken, 2)
hear(&spoken, 4, .silence)
let last = spoken.next()!
expect(seconds(last), 1.5, "a pause does not wait for the answer before")
spoken.answer(last, "Build the page.")
spoken.answer(second, "build the pa")
expect([spoken.text, "\(spoken.settled)"], ["Build the page.", "true"], "a late answer changes nothing")
hear(&spoken, 6, .silence)
let onceMore = spoken.next()!
expect([seconds(onceMore), spoken.settled ? 1 : 0], [2.1, 1], "a pause that lasts is read once more, and nobody waits for it")
spoken.answer(onceMore, "Build the page. Send it.")
expect(spoken.text, "Build the page. Send it.", "a soft last word comes after all")
hear(&spoken, 30, .silence)
expect(seconds(spoken.next()), nil, "silence is not read again and again")

// The last question was asked in the middle of the last word, and the rest of it is not loud enough to be surely a voice.
var falling = Recording()
hear(&falling, 10)
falling.answer(falling.next()!, "never")
hear(&falling, 2, .stir)
hear(&falling, 4, .silence)
let whole = falling.next()!
expect([seconds(whole), whole.guess ? 1 : 0], [1.6, 0], "the end of a word is read, too")
falling.answer(whole, "never mind")
hear(&falling, 1, .stir)
hear(&falling, 4, .silence)
expect(seconds(falling.next()), nil, "a click is no word")
var hasty = Recording()
hear(&hasty, 10)
hasty.answer(hasty.next()!, "send")
hear(&hasty, 1, .stir)
hasty.finish()
expect([hasty.settled ? 1 : 0, seconds(hasty.next())], [0, 1.1], "nor is it lost when the microphone is closed")

var stuck = Recording()
var asked: [Double] = []
for _ in 0..<60 { hear(&stuck, 1); if let request = stuck.next() { asked.append(seconds(request)!) } }
expect(asked, [0.5, 0.9, 1.3], "a slow answer does not stop the words, and questions do not pile up")

var failing = Recording()
hear(&failing, 10)
failing.finish()
let lost = failing.next()!
expect(seconds(failing.next()), nil, "the end is read once")
failing.answer(lost, nil)
expect(failing.settled, false, "a failure loses nothing")
failing.answer(failing.next()!, "there")
expect([failing.text, "\(failing.settled)"], ["there", "true"], "the second try")

var long = Recording()
hear(&long, 210)
hear(&long, 4, .silence)
long.answer(long.next()!, "Beginning.")
hear(&long, 5, .silence)
long.answer(long.next()!, "Beginning.")
hear(&long, 1, .silence)
hear(&long, 10)
let rest = long.next()!
expect(seconds(rest), 1.1, "a new part after a long one, with the silence before it")
long.answer(rest, "End.")
expect(long.text, "Beginning. End.", "both parts")

var quiet = Recording()
hear(&quiet, 40, .silence)
expect(seconds(quiet.next()), nil, "an empty room")
hear(&quiet, 6, .stir)
expect(seconds(quiet.next()), nil, "something stirs")
hear(&quiet, 1, .stir)
let guess = quiet.next()!
expect([seconds(guess), guess.guess ? 1 : 0], [2.5, 1], "maybe a soft voice, with some of the silence before it")

// Forty seconds without a pause, a little quieter at 37.
var fluent = Recording()
hear(&fluent, 370, loud: 900)
hear(&fluent, 1, loud: 100)
hear(&fluent, 29, loud: 900)
fluent.answer(fluent.next()!, "one two three")
hear(&fluent, 4, loud: 900)
let before = fluent.next()!
expect(seconds(before), 37.05, "cut at the quietest moment")
let after = fluent.next()!
expect(seconds(after), 3.35, "and the rest on its own")
fluent.answer(after, "three four")
expect([fluent.text, "\(fluent.settled)"], ["one two three", "false"], "nothing is shown twice")
fluent.answer(before, nil)
fluent.answer(fluent.next()!, "One, two,")
expect([fluent.text, "\(fluent.settled)"], ["One, two, three four", "true"], "both sides of the cut")

/// Forty seconds of speech with a breath every four, to a service that answers after half a second: questions, seconds read.
func cost(_ pace: Recording.Pace) -> (questions: Int, seconds: Double, text: String) {
    var talk = Recording(pace), open: [(due: Int, request: Recording.Request)] = [], asked = 0, read = 0.0
    for tenth in 0..<420 {
        if tenth < 400 { hear(&talk, 1, tenth % 40 >= 36 ? .silence : .voice, loud: 900) } else if tenth == 400 { talk.finish() }
        while let request = talk.next() { open.append((tenth + 5, request)); asked += 1; read += seconds(request)! }
        for one in open where one.due == tenth { talk.answer(one.request, "\(Int(seconds(one.request)!))s") }
        open.removeAll { $0.due == tenth }
    }
    expect(talk.settled, true, "all of it is read")
    return (asked, read, talk.text)
}
let quick = cost(.quick), sparing = cost(.sparing)
expect(quick.questions > 60, true, "the words keep up: \(quick.questions) questions, \(Int(quick.seconds)) s")
expect(sparing.questions <= 20 && sparing.seconds < 130, true, "a service that counts is spared: \(sparing.questions) questions, \(Int(sparing.seconds)) s")

// The words as they are shown.
/// Readings, one after another; one that ends in "|" was made in a pause.
func shown(_ readings: String...) -> [String] {
    var steady = Steady()
    return readings.map { steady.read($0.replacingOccurrences(of: "|", with: ""), complete: $0.hasSuffix("|")); return steady.text } + [steady.whole]
}
expect(shown("Так.", "Так, смотри.", "Так, смотри, у нас.", "Так, смотри, у нас есть."), ["", "Так", "Так, смотри, у", "Так, смотри, у нас", "Так, смотри, у нас."], "a word comes when it is whole")
expect(shown("Go", "Go there.|", "Go there, and", "Go there and back.|"), ["", "Go there", "Go there", "Go there and back", "Go there and back."], "and what stands before it comes with it")
expect(shown("Он ещё тут.|", "он еще тут и", "Он, ещё тут, и там.|"), ["Он ещё тут", "Он ещё тут", "Он ещё тут, и там", "Он ещё тут, и там."], "other letters and commas change nothing")
expect(shown("Fix the Sony page.|", "Fix the sonnet page now", "Fix the Sony page now and", "Fix the sonnet page now and then.|"), ["Fix the Sony page", "Fix the Sony page", "Fix the Sony page now", "Fix the Sony page now and then", "Fix the Sony page now and then."], "two spellings that take turns")
expect(shown("In the tab at all.|", "In tabata fix", "In tabata fix the", "In tabata fix the menu", "In tabata fix the menu now.|").last, "In tabata fix the menu now.", "what was really misheard is put right")
expect(shown("Send i.|", "Send it.|"), ["Send i", "Send it", "Send it."], "the last word is put right at once")
expect(shown("И приложи скриншот|", "и приложи скриншит. Отправляй.|").last, "И приложи скриншот. Отправляй.", "what follows a word in doubt is not lost")
expect(shown("One two three.|", "", "One two three.|"), ["One two three", "One two three", "One two three", "One two three."], "nothing heard takes nothing back")
expect(shown("新しいページを", "新しいページを作って", "新しいページを作ってください。|").last, "新しいページを作ってください。", "a language without spaces")
var endless = Steady(), sentence = "", began = Date()
for n in 0..<600 { sentence += "word\(n % 7) "; if n % 3 == 0 { endless.read(sentence, complete: false) } }
expect(endless.text.split(separator: " ").count >= 596, true, "a long dictation")

/// How a voice of that loudness in a room of that loudness is taken: seconds of voice, seconds without any.
func listen(voice: Float, room: Float, seconds: Int) -> [Int] {
    var gate = LoudnessGate(), voiced = 0, longest = 0, silent = 0
    for moment in 0..<seconds * 20 {
        // Fluent speech: syllables of uneven loudness and a short gap every two seconds.
        let level = moment % 40 >= 36 ? room : max(room, voice * [1, 0.6, 1.3, 0.35][moment % 4])
        if gate.feed(level) == .voice { voiced += 1; silent = 0 } else { silent += 1; longest = max(longest, silent) }
    }
    return [voiced / 20, longest / 20]
}
expect(listen(voice: 0.03, room: 0.003, seconds: 120)[1], 0, "two minutes of fluent speech stay a voice")
expect(listen(voice: 0.1, room: 0.01, seconds: 120)[1], 0, "in a noisy room, too")
expect(listen(voice: 0, room: 0.003, seconds: 60), [0, 60], "an empty room is no voice")
expect(listen(voice: 0, room: 0.02, seconds: 60)[0] <= 10, true, "a new noise is soon taken for the room")

/// Plays (time, option down, other modifiers, input count) samples at 30 ms steps.
func taps(_ script: [(TimeInterval, Bool, Bool, UInt32)]) -> [DoubleTap.Gesture] {
    var detector = DoubleTap(), fired: [DoubleTap.Gesture] = [], index = 0
    var time = 0.0
    while time < (script.last?.0 ?? 0) + 0.6 {
        while index + 1 < script.count, script[index + 1].0 <= time { index += 1 }
        let state = script[index].0 <= time ? script[index] : (0, false, false, 0)
        if let gesture = detector.feed(.init(time: time, down: state.1, otherModifiers: state.2, otherInput: state.3)) { fired.append(gesture) }
        time += 0.03
    }
    return fired
}
expect(taps([(0.1, true, false, 0), (0.2, false, false, 0), (0.35, true, false, 0), (0.45, false, false, 0)]), [.first, .press, .tap], "double tap")
expect(taps([(0.1, true, false, 0), (0.2, false, false, 0), (0.35, true, false, 0), (0.7, false, false, 0)]), [.first, .press, .tap], "a slow second tap")
expect(taps([(0.1, true, false, 0), (0.2, false, false, 0), (0.35, true, false, 0), (2.5, false, false, 0)]), [.first, .press, .hold], "a hold, once")
expect(taps([(0.1, true, false, 0), (0.2, false, false, 0), (0.35, true, false, 0), (0.5, true, false, 1), (2.5, false, false, 1)]), [.first, .press, .nothing], "a hold for a shortcut")
expect(taps([(0.1, true, false, 0), (0.2, false, false, 0), (0.35, true, false, 0), (0.45, true, true, 0), (0.6, false, false, 0)]), [.first, .press, .nothing], "a second press with Command")
expect(taps([(0.1, true, false, 0), (1.5, false, false, 0)]), [], "one hold")
expect(taps([(0.1, true, false, 0), (0.2, false, false, 0)]), [.first], "single tap")
expect(taps([(0.1, true, false, 0), (0.2, false, false, 0), (0.9, true, false, 0), (1.0, false, false, 0)]), [.first, .first], "too slow")
expect(taps([(0.1, true, false, 0), (0.8, false, false, 0), (0.9, true, false, 0), (1.0, false, false, 0)]), [.first], "long hold")
// ⌥⌥ with an arrow: the window has it, whatever the key counter says, and letting go of Option folds nothing.
var arrow = DoubleTap(), told: [DoubleTap.Gesture] = []
for (moment, option) in [true, true, false, false, true, true, true, true, false, false].enumerated() {
    if moment == 6 { arrow.spoil() }
    if let gesture = arrow.feed(.init(time: Double(moment) * 0.06, down: option, otherModifiers: false, otherInput: 0)) { told.append(gesture) }
}
expect(told, [.first, .press], "the second press with an arrow")
// Only the second of the two taps is a clean one.
expect(taps([(0.1, true, false, 0), (0.15, true, false, 1), (0.2, false, false, 1), (0.3, true, false, 1), (0.4, false, false, 1)]), [.first], "Option with a key")
expect(taps([(0.1, true, true, 0), (0.2, false, false, 0), (0.3, true, false, 0), (0.4, false, false, 0)]), [.first], "Option with Command")


// Tiles
func shape(_ tiles: Tiles?) -> String {
    switch tiles {
    case nil: "-"
    case .one(let id): id
    case .split(let axis, let parts): "(" + parts.map(shape).joined(separator: axis == .across ? "|" : "/") + ")"
    }
}
let one = Tiles.one("a")
let two = one.placing("b", at: .beside("a", .bottom))
expect(shape(two), "(a/b)", "a side chat opens below")
expect(two.frames["b"], CGRect(x: 0, y: 0.5, width: 1, height: 0.5), "and takes half")
expect(two.slits(of: ["b"])["b"], CGRect(x: 0, y: 1, width: 1, height: 0), "it comes in from the bottom")
expect(shape(two.placing("c", at: .beside("b", .top))), "(a/c/b)", "a third one in the same column")
expect(two.placing("c", at: .beside("b", .top)).slits(of: ["c"])["c"], CGRect(x: 0, y: 0.5, width: 1, height: 0), "comes in between")
let three = two.placing("c", at: .beside("b", .right))
expect(shape(three), "(a/(b|c))", "one above, two below")
expect(three.frames["c"], CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5), "a quarter")
let four = three.placing("d", at: .beside("a", .left))
expect(shape(four), "((d|a)/(b|c))", "two by two")
expect(shape(four.removing("d")), "(a/(b|c))", "closing one gives its room to its neighbour")
expect(shape(four.removing("d")?.removing("a")), "(b|c)", "a row that is left alone is no column")
expect(shape(one.removing("a")), "-", "nothing is left")
expect(shape(two.placing("c", at: .along(.left))), "(c|(a/b))", "along a whole side")
expect(shape(two.placing("c", at: .along(.top))), "(c/a/b)", "along a side of the same column")
expect(shape(four.placing("d", at: .over("c"))), "((c|a)/(b|d))", "two change places")
expect(shape(four.placing("e", at: .over("c"))), "((d|a)/(b|e))", "a new one takes a place")
expect(shape(four.placing("a", at: .along(.right))), "((d/(b|c))|a)", "one that is open moves")
// A file stands beside its chat like a chat, and goes with it.
let file = Tiles.file(of: "a"), read = one.placing("b", at: .beside("a", .right)).placing(file, at: .beside("a", .bottom))
expect(Tiles.owner(of: file), "a", "the file of a thread")
expect(Tiles.owner(of: "thr_file"), nil, "a thread is no file")
expect(shape(read), "((a/file a)|b)", "a file opens below its chat")
expect(read.chats, ["a", "b"], "it is no chat")
expect(shape(read.without("a")), "b", "the chat goes with its file")
expect(shape(read.without("b")), "(a/file a)", "another chat goes alone")
expect(shape(read.without(file)), "(a|b)", "the file goes alone, too")
expect(shape(one.placing(file, at: .beside("a", .right)).without("a")), "-", "a file is never left alone")
expect(read.slits(of: ["a", file]), ["a": CGRect(x: 0, y: 0, width: 0, height: 0.5), file: CGRect(x: 0, y: 0.5, width: 0, height: 0.5)], "both go to the side at once")
expect(read.slits(of: [file]), [file: CGRect(x: 0, y: 1, width: 0.5, height: 0)], "alone it goes down")
let window = CGSize(width: 400, height: 400)
expect(one.spot(for: "a", at: CGPoint(x: 10, y: 10), in: window), nil, "alone there is nowhere to go")
expect(one.spot(for: "b", at: CGPoint(x: 390, y: 200), in: window), .beside("a", .right), "to the right")
expect(one.spot(for: "b", at: CGPoint(x: 200, y: 200), in: window), .over("a"), "in its place")
expect(one.spot(for: "b", at: CGPoint(x: 500, y: 200), in: window), nil, "outside")
expect(two.spot(for: "c", at: CGPoint(x: 10, y: 100), in: window), .along(.left), "the brim is for the whole side")
expect(two.spot(for: "c", at: CGPoint(x: 50, y: 100), in: window), .beside("a", .left), "further in, for one chat")
expect(two.spot(for: "a", at: CGPoint(x: 200, y: 215), in: window), nil, "it is there already")
expect(two.spot(for: "a", at: CGPoint(x: 200, y: 370), in: window), .beside("b", .bottom), "past its neighbour")
expect(four.spot(for: "e", at: CGPoint(x: 5, y: 5), in: window), .over("d"), "a fifth one can only take a place")
expect(four.spot(for: "d", at: CGPoint(x: 395, y: 150), in: window), .along(.right), "an open one still fits anywhere")

// A window that becomes wider for a second column.
expect([one, two, three, four, read].map(\.columns), [1, 1, 2, 2, 2], "columns")
let narrow = CGRect(x: 300, y: 0, width: 500, height: 500), broad = CGRect(x: 80, y: 0, width: 940, height: 500)
func berth(_ x: CGFloat, _ y: CGFloat = 250, _ last: Berth? = nil, _ tiles: Tiles = one, _ id: String = "b") -> Berth? {
    Berth(for: id, at: CGPoint(x: x, y: y), after: last, among: tiles, narrow: narrow, wide: broad)
}
let kept = berth(780)
expect(kept.map { shape($0.tiles) }, "(a|b)", "a chat held at the side gets a column")
expect(kept?.frame(in: broad), CGRect(x: 550, y: 0, width: 470, height: 500), "in the wide window")
expect(berth(550), nil, "in the middle it takes the place of the other one, and needs no room")
expect(berth(550, 480), nil, "below it needs none either")
for x in stride(from: CGFloat(301), to: 800, by: 1) {
    // Whatever the pointer has asked for, the window stays with it while the pointer stands still.
    guard let first = berth(x) else { continue }
    expect(berth(x, 250, first), first, "the window does not go back and forth, x \(x)")
}
expect(berth(600, 250, kept), kept, "it holds in all of its room")
expect(berth(540, 250, kept), nil, "and is given up outside of it")
expect(berth(200, 250, kept).map { shape($0.tiles) }, "(b|a)", "the other side, where the narrow window does not reach")
expect(berth(200), nil, "that is not part of the narrow window")
expect(berth(1100, 250, kept), nil, "outside of the window")
expect(berth(780, 250, nil, read, "c"), nil, "there are columns already")
expect(berth(760, 100, nil, two, "c").map { shape($0.tiles) }, "((a|c)/b)", "beside one of two")
expect(berth(790, 100, nil, two, "c").map { shape($0.tiles) }, "((a/b)|c)", "beside both")
expect(berth(760, 100, nil, two, "b").map { shape($0.tiles) }, "(a|b)", "one that is open already")
expect(berth(780, 250, nil, one, "a"), nil, "the only one has nowhere to go")

// The spring that moves the window.
var metre = Swing(0.5, response: 0.4, damping: 1)
metre.target = 1
metre.advance(0.1)
var foot = metre
foot.rescale(by: 0.5)
foot.target = 0.5
metre.advance(0.1)
foot.advance(0.1)
expect(abs(foot.value * 2 - metre.value) < 0.0001, true, "in another measure it moves the same")
for damping: CGFloat in [1, 0.8] {
    var once = Swing(0, response: 0.4, damping: damping), often = once
    (once.target, often.target) = (100, 100)
    once.advance(0.15)
    for _ in 0..<15 { often.advance(0.01) }
    expect(abs(once.value - often.value) < 0.001 && abs(once.velocity - often.velocity) < 0.01, true, "late frames land in the same place, damping \(damping)")
    expect(once.value > 20 && once.value < 100, true, "it is on its way, damping \(damping)")
    let speed = once.velocity
    once.target = 0
    expect(once.velocity, speed, "turned round, it keeps its speed, damping \(damping)")
    once.advance(3)
    expect(once.settles(within: 0.1), true, "it comes to rest, damping \(damping)")
    expect(once.value, 0, "exactly there, damping \(damping)")
}
var critical = Swing(0, response: 0.4, damping: 1), highest: CGFloat = 0
critical.target = 100
for _ in 0..<200 { critical.advance(0.01); highest = max(highest, critical.value) }
expect(highest <= 100, true, "without a bounce it never goes too far")
expect(critical.settles(within: 0.1), true, "and settles")

var recent = Recent<Int, String>(limit: 10)
for n in 1...5 { recent.keep("\(n)", for: n, cost: 1) }
expect((1...5).map { recent.find($0) }, ["1", "2", "3", "4", "5"], "all of it fits")
for n in 6...12 { recent.keep("\(n)", for: n, cost: 1); _ = recent.find(1) }
expect([1, 2, 12].map(recent.has), [true, false, true], "what is used stays, the rest goes")
recent.keep("large", for: 20, cost: 100)
expect(recent.find(20), "large", "even what is larger than the limit is there at first")
recent.keep("new", for: 20, cost: 1)
expect(recent.find(20), "new", "the last one counts")

// From thread to thread.
let list = ["a", "b", "c", "d", "e"], some: Set = ["b", "d"]
func walk(_ ways: [Int], from: String?, _ stops: Set<String>) -> [String?] { var at = from; return ways.map { at = Walk.step($0, in: list, stops: stops, from: at) ?? at; return at } }
expect(walk([1, 1, -1, -1, -1], from: "d", Set(list)), ["e", "a", "e", "d", "c"], "all in their order, and round")
expect(walk([1, 1, 1, -1], from: "a", some), ["b", "d", "b", "d"], "only the active ones, in the same order")
expect([Walk.step(1, in: list, stops: some, from: nil), Walk.step(-1, in: list, stops: some, from: nil), Walk.step(-1, in: list, stops: Set(list), from: "new")], ["b", "d", "e"], "from no thread, or one that is not in the list, it starts at an end")
expect([Walk.step(1, in: list, stops: some, from: "c"), Walk.step(-1, in: list, stops: some, from: "c")], ["d", "b"], "a quiet thread knows its neighbours")
expect([Walk.step(1, in: list, stops: ["c"], from: "c"), Walk.step(1, in: list, stops: [], from: "a"), Walk.step(1, in: [], stops: [], from: nil)], [nil, nil, nil], "nowhere to go")

// Shortcuts.
for text in ["command+e", "option+right", "control+option+shift+command+comma", "option option", "command+equals", "command+\\", "f5", "option+a+down", "option+shift+k+left"] { expect(Chord(text)?.text, text, "a chord is written as it was read") }
expect(["option+right", "option option", "command+return", "control+shift+space", "command+comma", "option+a+down"].map { Chord($0)!.shown }, ["⌥→", "⌥⌥", "⌘↩", "⌃⇧Space", "⌘,", "⌥A↓"], "and shown as on the keys")
expect(["", "command", "command command command", "option command", "hyper+e", "command+ü", "a a", "option+a+a", "option+a+b+c", "a+option+b"].compactMap(Chord.init), [], "what is no chord is none")
expect(Chord.names[124], "right", "keys by their number")

let usual = Shortcuts()
expect(usual.changes, "", "nothing differs at first")
expect(Shortcuts.Action.allCases.flatMap { action in action.usual.filter { usual.verdict(on: $0, for: action) != .free } }, [], "the usual keys are all allowed, and nobody else's")
expect([usual.action(for: Chord("command+e")!), usual.action(for: Chord("option+]")!), usual.action(for: Chord("option option")!), usual.action(for: Chord("option+right")!)], [.wide, .wide, nil, nil], "keys in the window")
expect(usual.taps, [.option], "one modifier is watched for taps")

expect(usual.verdict(on: Chord("command+s")!, for: .wide), .taken([.sideChat]), "somebody has them")
expect(usual.verdict(on: Chord("option option")!, for: .open), .free, "a tap and a hold get along")
expect(usual.verdict(on: Chord("option+down")!, for: .model), .taken([.nextThread]), "taken goes before the caret")
expect(usual.verdict(on: Chord("option+a")!, for: .model), .taken([.next, .previous]), "what others begin with is taken, too")
expect([usual.verdict(on: Chord("option+[+down")!, for: .next), usual.verdict(on: Chord("option+a+left")!, for: .model)], [.taken([.sidebar]), .free], "and one that is in use begins nothing")
expect(usual.verdict(on: Chord("command+left")!, for: .model), .onlyWithoutText, "these move the caret")
expect(usual.verdict(on: Chord("command+up")!, for: .next), .free, "a step is always one")
func refused(_ text: String, _ action: Shortcuts.Action, _ system: Set<Chord> = []) -> Bool { if case .refused = usual.verdict(on: Chord(text)!, for: action, system: system) { true } else { false } }
expect(["command+v", "a", "shift+a", "a+down", "command+a+down", "shift+return", "left", "option option"].map { refused($0, .wide) }, Array(repeating: true, count: 8), "keys for the text stay there")
expect(["command+k", "control+a", "f5", "shift+command+left", "option+k", "option+shift+k"].map { refused($0, .wide) }, Array(repeating: false, count: 6), "and others may be used")
expect(["command+k", "option+a", "option+shift+a", "control+c", "option+right", "control+option+a+down"].map { refused($0, .open) }, Array(repeating: true, count: 6), "no key is taken from all other apps that they need")
expect(["option+space", "control+option+p", "f13", "command command"].map { refused($0, .open) }, Array(repeating: false, count: 4), "these they can do without")
expect(refused("control+shift+up", .open, [Chord("control+shift+up")!]), true, "what macOS uses itself is not taken from it")
expect(refused("control+up", .wide, [Chord("control+up")!]), false, "in the window, what arrives can be used")

var mine = Shortcuts()
mine.give(Chord("command+s")!, to: .wide, insteadOf: Chord("command+e")!)
expect(mine[.wide].map(\.text) + mine[.sideChat].map(\.text), ["option+]", "command+s"], "given to one, gone from the other")
expect(mine.changes, "sideChat = \nwide = option+], command+s", "both are written down")
expect(Shortcuts(mine.changes), mine, "and read again")
mine.give(Chord("command+k")!, to: .sideChat)
mine.take(Chord("option+]")!, from: .wide)
expect(mine[.sideChat].map(\.text) + mine[.wide].map(\.text), ["command+k", "command+s"], "one more, and one less")
mine.give(Chord("command command")!, to: .open, insteadOf: Chord("option option")!)
expect(mine.taps, [.option, .command], "taps of two modifiers")
mine.give(Chord("command+k")!, to: .sideChat, insteadOf: Chord("command+k")!)
expect(mine[.sideChat].map(\.text), ["command+k"], "the same once more changes nothing")
mine.give(Chord("option+a")!, to: .sideChat)
expect([mine[.next], mine[.previous], mine[.sideChat]].map { $0.map(\.text) }, [[], [], ["command+k", "option+a"]], "both that began with it lose their keys")
let written = Shortcuts("Wide = command+n\nmodel=command+n, command+v, command+j, command+l, command+p\nnonsense\nstop =\nwide = command+b")
expect([written[.wide], written[.new], written[.model], written[.stop]].map { $0.map(\.text) }, [["command+n"], [], ["command+j", "command+l"], []], "written by hand: the first one gets the keys, before the usual ones, and what is not allowed is left out")

// The menu bar of a MacBook, with the notch from 663 to 848. The last icon reaches over the edge, as macOS has it.
func row(_ places: (x: CGFloat, width: CGFloat)..., y: CGFloat = 0, height: CGFloat = 33) -> [CGRect] { places.map { CGRect(x: $0.x, y: y, width: $0.width, height: height) } }
func free(_ icons: [CGRect], _ menus: [CGRect]? = []) -> MenuBar.Free { MenuBar.free(around: 663...848, on: CGRect(x: 0, y: 0, width: 1512, height: 982), bar: 32, icons: icons, menus: menus) }
let icons = row((1370, 144), (1028, 40), (1068, 38))
expect(free(icons), .init(right: 180), "up to the first icon")
expect(free(icons, nil), .init(left: nil, right: 180), "without the permission nobody knows about the menus")
expect(free(icons, row((10, 34), (497, 69), (566, 48))), .init(left: 49, right: 180), "and up to the last menu")
expect(free(icons, row((566, 90), (848, 50))), .init(left: 7, right: 0), "menus go on behind the notch")
expect([free([], row((566, 90))), free([], nil)], [.init(), .init()], "in a full screen there is no menu bar")
expect(free(row((-4000, 38), (700, 38), (1100, 38))), .init(right: 252), "hidden icons do not count")
// Since macOS 27 all of it is one picture. Its lines: two without anything, then what is asked for.
func seen(_ places: Range<Int>..., on back: [UInt8] = [0, 0, 0, 0], ink: [UInt8] = [255, 255, 255, 255]) -> MenuBar.Free {
    let empty = (0..<1512).flatMap { _ in back }, line = (0..<1512).flatMap { x in places.contains { $0.contains(x) } ? ink : back }
    return MenuBar.free(around: 663.5...848.5, in: MenuBar.columns(empty + empty + line + empty, width: 1512))
}
expect(seen(20..<33, 571..<598, 984..<1033, 1050..<1070), .init(left: 53.5, right: 135.5), "up to the last menu, and to what macOS shows before the icons")
expect(seen(20..<33, 640..<700, 850..<900), .init(left: 0, right: 1.5), "menus go on behind the notch")
expect([seen(655..<660), seen()], [.init(left: 0), .init()], "no room at all, and nothing there")
expect(seen(571..<598, 984..<1033, on: [40, 44, 52, 255], ink: [120, 120, 120, 255]), .init(left: 53.5, right: 135.5), "a bar with a background, and pale letters")
expect(seen(700..<1000, on: [40, 44, 52, 255], ink: [60, 60, 70, 255]), .init(), "a shade is nothing")
expect(MenuBar.columns([], width: 1512), [], "no picture")
expect(free(row((900, 600), (1200, 30)) + row((860, 200), height: 300) + row((860, 40), y: 982)), .init(right: 352), "nor do other things, or another screen")

// What an agent may do by itself: the choice of bb's composer.
expect(Mode.fitting(.full, [.edits, .auto, .full]), .full, "what was asked for")
expect(Mode.fitting(nil, [.edits, .auto, .full]), .auto, "a project nobody has worked in yet")
expect(Mode.fitting(.auto, [.edits, .full]), .full, "an agent without an automatic review")
expect(Mode.fitting(.edits, [.full]), .full, "an agent that knows only one")
expect(Mode.fitting(.full, [.edits]), .edits, "a machine that allows no more")
expect(Mode.fitting(.full, []), nil, "nobody knows what there is, and bb decides")
expect(Mode.edits.about(for: "codex") == Mode.edits.about(for: "claude-code"), false, "the same mode, kept to in two ways")
expect(Mode.full.about(for: "claude-code"), "Claude never asks, and can change any file and run any command on the machine.", "the name of the agent")
expect(Mode.auto.about(for: "acp-somebody"), Mode.auto.about(for: nil), "of an agent nobody has described, only the general is said")

let fast = [Tier(id: "fast", label: "Fast", about: "")], both = fast + [Tier(id: "ultrafast", label: "Ultrafast", about: "")]
expect(Tier.fitting("fast", fast), "fast", "a model that has what was chosen")
expect(Tier.fitting("ultrafast", fast), "default", "one that does not")
expect(Tier.fitting(nil, both), "default", "nothing was chosen")
expect(Tier.fitting("fast", []), "default", "a model with a single speed")
expect(Tier.fitting("fast", nil), nil, "nobody knows, and bb decides")
expect(Tier.change(from: "fast", to: nil, fast), nil, "it stays as it is, and bb hears nothing of it")
expect(Tier.change(from: "default", to: "fast", fast), "fast", "switched on")
expect(Tier.change(from: "fast", to: "default", fast), "default", "switched off")
expect(Tier.change(from: "fast", to: nil, []), "default", "another model that is not as fast")
expect(Tier.change(from: "default", to: "fast", []), nil, "chosen for a model that has it, and the one now has not")
expect(Tier.change(from: "fast", to: nil, nil), nil, "nobody knows")

// What a “/”, a “$” and an “@” offer.
expect(["/re", "say (/re", "a /", "$", "cost $5", "src/app", "and/or ", "/re view", "a\u{FFFC}/re", "/usr/bin"].map { Hints.asked(before: $0).map { $0.sign + "|" + $0.query } ?? "" },
       ["/|re", "/|re", "/|", "$|", "$|5", "", "", "", "/|re", "/|usr/bin"], "a sign counts only at the beginning of a word")
func command(_ name: String, _ source: String = "skill", _ origin: String = "user", about: String? = nil) -> Command {
    try! JSONDecoder().decode(Command.self, from: JSONSerialization.data(withJSONObject: ["name": name, "about": about ?? NSNull(), "source": source, "origin": origin, "signs": source == "skill" ? ["/", "$"] : ["/"], "goes": false] as [String: Any]))
}
let commands = [command("plan", "command"), command("clear", "command", "builtin"), command("code-review", about: "Looks for bugs"), command("kit:review"), command("recap"), command("review", "command", "project")]
func meant(_ query: String, _ sign: String = "/") -> [String] { Command.meant(by: query, behind: sign, of: commands).map(\.name) }
expect(meant(""), ["code-review", "kit:review", "recap", "review", "plan", "clear"], "skills first, and what the agent brings along last")
expect(meant("review"), ["review", "kit:review", "code-review"], "the one of that name first")
expect(meant("Re"), ["kit:review", "recap", "code-review", "review"], "each sort stays together")
expect([meant("crv"), meant("bugs"), meant("", "$"), meant("5"), meant("zz")], [["code-review"], ["code-review"], ["code-review", "kit:review", "recap"], [], []], "letters in their order, words of the description, and no numbers")

let app = try! JSONDecoder().decode(FoundPath.self, from: Data(#"{"path":"src/app.ts","name":"app.ts","folder":false,"stored":false}"#.utf8)).mark
let src = try! JSONDecoder().decode(FoundPath.self, from: Data(#"{"path":"src","name":"src","folder":true,"stored":false}"#.utf8)).mark
let log = try! JSONDecoder().decode(FoundPath.self, from: Data(#"{"path":"run.log","name":"run.log","folder":false,"stored":true}"#.utf8)).mark
expect([app, src, log].map { $0.text + " " + $0.short }, ["@src/app.ts @app.ts", "@src/ @src/", "@thread-storage:run.log @run.log"], "bb gets the whole way, the field shows the name")
expect(command("tidy").mark("$").body["resource"] as? [String: String], ["kind": "command", "label": "tidy", "trigger": "$", "name": "tidy", "source": "skill", "origin": "user"], "as bb keeps it")
let picked = [src, app, command("review").mark("/"), command("review-all").mark("/")]
func standing(_ text: String) -> [String] { Picked.found(picked, in: text).map { (text as NSString).substring(with: $0.place) } }
expect(standing("🙂 /review @src/app.ts:12 (/review-all) in @src/."), ["/review", "@src/app.ts", "/review-all", "@src/"], "each word as a whole")
expect(standing("/reviews a/review /review/it @src/b.ts @src/app.tsx /review:it"), [], "a part of another word is none")
expect([Hints.list(names: ["a", "b", "c", "d", "e"], files: ["f"], loose: ["g"], query: "x"), Hints.list(names: ["a"], files: ["f"], loose: ["g"], query: "x/"), Hints.list(names: ["a"], files: [], loose: ["g"], query: "x")],
       [["a", "b", "c", "d", "f", "e", "g"], ["f", "a", "g"], ["a", "g"]], "the best names stay where they are when the files come")

// What was said to the island goes out of every reading, wherever a new one puts it.
var cuts = Cuts()
cuts.cut("the second one", from: "send it to mint: it is ready, the second one")
expect(cuts.left(of: "send it to mint: it is ready, the second one"), "send it to mint: it is ready,", "the answer is no part of the message")
expect(cuts.left(of: "Send it to Mint, it is ready. The second one. And fix the second one, too."), "Send it to Mint, it is ready. And fix the second one, too.", "read once more, and what is said later stays")
expect(cuts.left(of: "send it to mint"), "send it to mint", "a reading that is still without the answer")
cuts.cut("первый", from: "send it to mint: it is ready, and look at cdn первый")
expect(cuts.left(of: "send it to mint: it is ready, the second one and look at cdn первый, please"), "send it to mint: it is ready, and look at cdn please", "one answer after another")
var near = Cuts()
near.cut("The second", from: "Send to the mint thread: fix the second page. The second")
expect(near.left(of: "Send to the mint thread: fix the second page. The second."), "Send to the mint thread: fix the second page.", "the same words close by belong to the message")
expect(Cuts.without("номер два", in: "Номер два: номер два. Поправь шапку"), "Номер два: Поправь шапку", "the last one is the answer")
expect(Cuts.without("最初", in: "最初。ヘッダーを直して"), "ヘッダーを直して", "a language without spaces")

// When a waiting message goes, and what its place in the queue is once it was dragged.
var here = Calendar(identifier: .gregorian)
here.timeZone = TimeZone(identifier: "UTC")!
let noon = Date(timeIntervalSince1970: 1_798_718_400), german = Locale(identifier: "de_DE")
func named(_ hours: Double) -> String { Moment.name(noon + hours * 3600, seen: noon, calendar: here, locale: german) }
expect([named(2), named(22), named(46)], ["14:00", "tomorrow 10:00", "Jan 2, 10:00"], "a moment today, tomorrow and later")
expect([0, 44.2, 60, 3599, 7300, 200_000].map { Moment.left(until: noon + $0, seen: noon) }, [nil, "45s", "1m", "59m", "2h", "2d"], "how long until then")
let rows: [CGFloat] = [22, 38, 22, 22]
expect([0, 18, 20, 60, 72, 900].map { Rows.place(of: 0, draggedBy: $0, heights: rows) }, [0, 0, 1, 2, 3, 3], "down, past the middle of each")
expect([-10, -12, -40, -42, -900].map { Rows.place(of: 3, draggedBy: $0, heights: rows) }, [3, 2, 2, 1, 0], "and up")
expect(Rows.place(of: 9, draggedBy: 40, heights: rows), 9, "a row that has just gone")
expect([Rows.moved(["a", "b", "c"], from: 2, to: 0), Rows.moved(["a", "b", "c"], from: 0, to: 1), Rows.moved(["a"], from: 0, to: 3)], [["c", "a", "b"], ["b", "a", "c"], ["a"]], "the new order")

// The short list of a project. The same lists as in tests/preview.test.mjs of Quiet Sidebar.
typealias Row = ListRow
func many(_ count: Int) -> [Row] { (1...count).map { Row(id: "a\($0)", depth: 0, below: 0, under: []) } }
func family(_ count: Int) -> [Row] { [Row(id: "a1", depth: 0, below: count, under: [])] + (2...count + 1).map { Row(id: "a\($0)", depth: 1, below: 0, under: ["a1"]) } }
func seen(_ rows: [Row], grouped: Bool = true, closed: Set<String> = [], opened: Set<String> = [], collapsed: Bool = false, full: Bool = false, urgent: String? = nil, stays: String? = nil) -> [String] {
    let section = ListSection(id: grouped ? "a" : nil, rows: rows)
    let view = ListPreview.view(section, folded: ListPreview.folded([section], closed: closed, opened: opened, helpers: 3), collapsed: collapsed, full: full, most: 5, urgent: { $0 == urgent }, stays: { $0 == stays })
    return [view.rows.map(\.id).joined(separator: " "), "\(view.count)", "\(view.more)"]
}
expect(seen(many(8)), ["a1 a2 a3 a4 a5", "8", "3"], "the first five of a project")
expect(seen(many(8), full: true), ["a1 a2 a3 a4 a5 a6 a7 a8", "8", "3"], "all of them")
expect(seen(many(8), collapsed: true), ["", "8", "0"], "a folded project")
expect([seen(many(8), stays: "a7"), seen(many(8), urgent: "a8")], [["a1 a2 a3 a4 a5 a7", "8", "2"], ["a1 a2 a3 a4 a5 a8", "8", "2"]], "what matters is in sight")
expect(seen(many(8), grouped: false), ["a1 a2 a3 a4 a5 a6 a7 a8", "0", "0"], "a list without projects is whole")
expect([seen(family(3)), seen(family(3), closed: ["a1"]), seen(family(4)), seen(family(4), opened: ["a1"]), seen(family(4), stays: "a3")],
       [["a1 a2 a3 a4", "1", "0"], ["a1", "1", "0"], ["a1", "1", "0"], ["a1 a2 a3 a4 a5", "1", "0"], ["a1 a3", "1", "0"]], "a large family starts folded")
let chain = (1...5).map { at in Row(id: "a\(at)", depth: at - 1, below: at < 5 ? 1 : 0, under: (1..<at).map { "a\($0)" }) }
expect(seen(chain), ["a1", "1", "0"], "and so does a long chain")
let twins = [ListSection(id: "a", rows: family(4) + [Row(id: "b", depth: 0, below: 0, under: [])]), ListSection(id: "c", rows: [Row(id: "c1", depth: 0, below: 0, under: [])])]
let shown = zip(twins, [false, true]).map { ListPreview.view($0, folded: ["a1"], collapsed: $1, full: false, most: 1, urgent: { _ in false }, stays: { _ in false }) }
let tellers = ListPreview.lines(of: twins, shown: shown)
expect(["a1", "a3", "b", "c1"].map { tellers[$0] }, [.thread("a1"), .thread("a1"), .more("a"), .project("c")], "the line that tells of a thread")

// The buttons on a thread.
expect([Deed.buttons("side, pin,archive"), Deed.buttons("none"), Deed.buttons("pin pin fly rename side link")], [[.side, .pin, .archive], [], [.pin, .rename, .side]], "known ones, each once, and three at most")
expect([Deed.text([.pin, .link]), Deed.text([])], ["pin, link", "none"], "as the setting has them")
let pair: [Deed] = [.side, .pin], trio = pair + [.archive]
expect([Deed.place(.link, at: 2, in: pair), Deed.place(.link, at: 0, in: pair), Deed.place(.pin, at: 0, in: trio), Deed.place(.side, at: 2, in: pair), Deed.place(.pin, at: nil, in: trio), Deed.place(.link, at: 1, in: [])],
       [[.side, .pin, .link], [.link, .pin], [.pin, .side, .archive], [.pin, .side], [.side, .archive], [.link]], "put into a place")

print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
