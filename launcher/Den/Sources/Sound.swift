import AVFoundation

/// Den's own short UI sounds (synthesised for Den, in Sounds/). They follow the silent switch
/// and mix with whatever else is playing.
enum UISound: String, CaseIterable {
    case move, select, back, launch

    private static var players: [UISound: AVAudioPlayer] = {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        var out: [UISound: AVAudioPlayer] = [:]
        for s in UISound.allCases {
            guard let url = Bundle.main.url(forResource: s.rawValue, withExtension: "wav"),
                  let p = try? AVAudioPlayer(contentsOf: url) else { continue }
            p.volume = s == .move ? 0.45 : 0.6
            p.prepareToPlay()
            out[s] = p
        }
        return out
    }()

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "den.sounds") as? Bool ?? true
    }

    func play() {
        guard UISound.enabled, let p = UISound.players[self] else { return }
        p.currentTime = 0
        p.play()
    }
}
