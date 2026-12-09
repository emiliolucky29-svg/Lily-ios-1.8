import Foundation
import Observation
import YTMAudio
import YTMCore

/// Settings changes take effect as made: normalisation within the few seconds the engine has scheduled, quality,
/// crossfade and Automix from the next song queued, speed and the cache's cap at once.
extension PlayerController {
    public func toggleMute() {
        settings.value.muted.toggle()
        apply(settings.value)
    }

    public func cycleShuffle() {
        settings.value.shuffle = switch settings.value.shuffle {
        case .off: .on
        case .on: .smart
        case .smart: .off
        }
        apply(settings.value)
    }

    /// As the queue's own Shuffle button turns it on or off, leaving Smart Shuffle to Settings, which cycles the three.
    public func setShuffle(_ on: Bool) {
        guard (settings.value.shuffle != .off) != on else { return }
        settings.value.shuffle = on ? .on : .off
        apply(settings.value)
    }

    public func cycleRepeat() {
        settings.value.repeatMode = switch settings.value.repeatMode {
        case .off: .all
        case .all: .one
        case .one: .off
        }
        apply(settings.value)
    }

    public func setRepeat(_ mode: RepeatMode) {
        guard settings.value.repeatMode != mode else { return }
        settings.value.repeatMode = mode
        apply(settings.value)
    }

    /// Off, then similar songs after the queue's own, as the queue's AutoPlay button turns it.
    public func toggleAutoplay() {
        settings.value.autoplay.toggle()
        apply(settings.value)
    }

    /// The fourth of the queue's buttons: no blend, a crossfade, or Automix, which our engine really plans from
    /// both songs' sound. Each is the setting Settings ▸ Playback keeps.
    public func cycleTransition() {
        let current = settings.value
        if current.automix {
            settings.value.automix = false
            settings.value.crossfade = false
        } else if current.crossfade {
            settings.value.automix = true
        } else {
            settings.value.crossfade = true
        }
        apply(settings.value)
    }

    /// Plays go to the account's YouTube history, and their watch time with them.
    var reportsToYouTube: Bool { signedIn && settings.value.youtubeHistory }

    /// Call after signing in or out. Dropping the saved Home, the old account's, is the caller's job.
    public func accountDidChange() async {
        recorder.forgetWatch()
        chooser.reset()
        premiumStatus = .unknown
        settings.value.premiumAccount = false
        settings.value.noPremium = false
        signedIn = await music.isSignedIn
        // Streams kept are the old account's, Premium ones too.
        prefetcher.clear()
        preparePremium()
        if let id = current?.id { loadRating(of: id) }
    }

    func followSettings() {
        let settings = settings
        listening.append(Task { [weak self] in
            for await value in Observations({ settings.value }) {
                self?.apply(value)
            }
        })
    }

    /// Live from Sound Lab: the preference is kept, and the running engine is told now.
    public func setSpatialCandidate(_ candidate: String) {
        if settings.value.spatialCandidate != candidate { settings.value.spatialCandidate = candidate }
        if audio.spatialCandidate != candidate { audio.spatialCandidate = candidate }
    }

    /// Live from Sound Lab: the measured set is kept, and the renderer is built again from it while the sound carries
    /// on from the same position. A candidate change never does that.
    public func setSpatialProfile(_ profile: String) {
        guard Settings.spatialProfiles.contains(profile) else { return }
        if settings.value.spatialProfile != profile { settings.value.spatialProfile = profile }
        if audio.spatialProfile != profile { audio.spatialProfile = profile }
    }

    /// Live from Sound Lab: the acoustic room is kept, and the renderer is built again from it at the same position.
    public func setSpatialAcoustic(_ acoustic: String) {
        if settings.value.spatialAcoustic != acoustic { settings.value.spatialAcoustic = acoustic }
        if audio.spatialAcoustic != acoustic { audio.spatialAcoustic = acoustic }
    }

    /// Live from Sound Lab: which Enhanced pipeline runs, without restarting the song and without changing the
    /// candidate. Version 3's own branches reset for the new strategy inside the stage.
    public func setSpatialEnhanced(_ strategy: String) {
        guard HybridEnhancedV3Configuration.Strategy(rawValue: strategy) != nil else { return }
        if settings.value.spatialEnhanced != strategy { settings.value.spatialEnhanced = strategy }
        if audio.spatialEnhanced != strategy { audio.spatialEnhanced = strategy }
    }

    /// Sound Lab only: add or remove one ablation of Enhanced's protections or mechanisms. The stage is built again
    /// with it, at the same position; the shipped profile never carries one.
    public func setSpatialEnhancedAblation(_ name: String, on: Bool) {
        guard let ablation = HybridEnhancedV3Configuration.Ablation(rawValue: name) else { return }
        var list = HybridEnhancedV3Configuration.Ablation.set(settings.value.spatialAblations)
        if on { list.insert(ablation) } else { list.remove(ablation) }
        let stored = list.map(\.rawValue).sorted().joined(separator: ",")
        if settings.value.spatialAblations != stored { settings.value.spatialAblations = stored }
        if audio.spatialAblations != stored { audio.spatialAblations = stored }
    }

    /// Does only what changed since the settings last applied.
    func apply(_ new: Settings) {
        let old = applied
        applied = new
        if audio.isMuted != new.muted { audio.isMuted = new.muted }
        let level = Self.level(new.normalise)
        if audio.normalise != level { audio.normalise = level }
        if audio.crossfeed != new.crossfeed { audio.crossfeed = new.crossfeed }
        if audio.widen != new.widen { audio.widen = new.widen }
        if audio.spatializeStereo != new.spatializeStereo { audio.spatializeStereo = new.spatializeStereo }
        if audio.spatialCandidate != new.spatialCandidate { audio.spatialCandidate = new.spatialCandidate }
        if audio.spatialProfile != new.spatialProfile { audio.spatialProfile = new.spatialProfile }
        if audio.spatialAcoustic != new.spatialAcoustic { audio.spatialAcoustic = new.spatialAcoustic }
        if audio.spatialEnhanced != new.spatialEnhanced { audio.spatialEnhanced = new.spatialEnhanced }
        if audio.spatialAblations != new.spatialAblations { audio.spatialAblations = new.spatialAblations }
        if audio.mono != new.mono { audio.mono = new.mono }
        if audio.balance != new.balance { audio.balance = new.balance }
        if audio.pauseOnUnplug != new.pauseOnUnplug { audio.pauseOnUnplug = new.pauseOnUnplug }
        if audio.cacheLimitBytes != new.audioCacheBytes { audio.cacheLimitBytes = new.audioCacheBytes }
        if audio.speed != new.speed {
            audio.speed = new.speed
            nowPlaying?.speed = new.speed
            publishPlayback()
        }
        if old?.equaliserEnabled != new.equaliserEnabled || old?.equaliserGains != new.equaliserGains {
            audio.equaliser = (new.equaliserEnabled, new.equaliserGains)
        }
        guard let old else { return }
        downloads.settingsChanged(from: old, to: new)
        // A song not yet played only shows what is on the phone, as at restore.
        if old.animatedArt != new.animatedArt, let current { nowPlaying?.showMotion(of: current, new.animatedArt, fetching: !isStopped) }
        if old.shuffle != new.shuffle {
            if new.shuffle != .smart {
                queue.removeRecommended()
                smart.reset()
            }
            queue.setShuffle(new.shuffle != .off)
        }
        if old.shuffle != new.shuffle || old.repeatMode != new.repeatMode {
            queueEdited()
        }
        if old.autoplay, !new.autoplay {
            // AutoPlay's recommendations stop being offered; the song playing and the queue's own songs stay.
            dropAutoplay()
        }
        if old.blockedArtists != new.blockedArtists {
            // Only those just blocked, so a song chosen by one blocked before stays.
            let added = new.blockedArtists.filter { !old.blockedArtists.contains(where: $0.matches) }
            if !added.isEmpty { leaveOutBlocked(added) }
        }
        if old.quality != new.quality {
            // Streams resolved ahead, or being resolved, at the old quality are dropped; the playing song carries on.
            queueing?.cancel()
            prefetcher.clear()
            gapless.forget()
            audio.setNext(nil, .gapless)
            preparePremium()
        } else if old.transition != new.transition {
            // A song queued, or being queued, with the old setting is queued again.
            dropQueuedNext()
        }
    }

    /// The engine's gain on top of the loudness correction: Quiet's 0.5 is 6 dB under Normal before the boost cap.
    private static func level(_ normalise: Normalise) -> Float? {
        switch normalise {
        case .off: nil
        case .quiet: 0.5
        case .normal: 1
        }
    }

    /// Prepares the Premium player script ahead, so the first song doesn't wait for it.
    func preparePremium() {
        guard signedIn, settings.value.quality == .high else { return }
        let music = music
        Task { await music.preparePremium() }
    }
}
