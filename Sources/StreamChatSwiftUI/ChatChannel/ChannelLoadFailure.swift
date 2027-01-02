//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import Foundation
import StreamChat

/// Why a channel could not be loaded when there was nothing cached to show. Drives the error
/// state of `ChatChannelView` (copy per case + Retry) and the app's
/// `Utils.channelLoadFailureHandler`.
///
/// Before (2026-09-06) every failed load was one boolean and one string, so an anti-spam
/// suspension refusing a brand-new DM (HTTP 429 with the backend's own copy and cooldown) read
/// as "Couldn't load this conversation" - the same as being offline (Jackie, image 1).
public enum ChannelLoadFailure: Equatable {
    /// The server refused to open the channel because the viewer is rate-limited. Today that is
    /// only the anti-spam suspension on `POST /chat/channels` for a fresh DM (host chats and
    /// existing channels have no limiter). Carries the backend copy and the remaining cooldown.
    case cooldown(ChatRejection)
    /// No usable network on the device.
    case offline
    /// The server shed the request (503 / code 9503) - worth a retry in a moment.
    case busy
    /// The server says the channel is gone (HTTP 404, never an auth rejection riding a 404): a
    /// row cached before the sync delta that removes it landed, most often a deleted account's
    /// DM (Jackie 11-03: a deleted account leaves no tell anywhere in the app), or a DM create
    /// refused for a gone or banned peer. The engine retires a cached row on the channel's own
    /// 403/404 (`forgetChannel`, `ChatChannelController+Store`), then `ChatChannelViewModel`
    /// offers `.retired` on the `.remove` change. Carries the rejection: a DM create's 404 has
    /// the backend's neutral copy ("This chat isn't available") for the app to toast; a GET 404
    /// and a retired row carry none, so the app pops in silence and nothing says why.
    case gone(ChatRejection)
    /// Anything else: no answer came, a refusal, an answer nobody could read, not known. Carries
    /// the engine's rejection when the error was the engine's: the built-in state says what it
    /// tells of the cause (`Cause`).
    case generic(ChatRejection?)

    /// The engine retired the channel under an open screen (`EntityChange.remove`): no wire
    /// rejection to carry, so a bare 404 with no copy, which keeps the app's handler silent.
    public static var retired: ChannelLoadFailure {
        .gone(ChatRejection(kind: .server, status: 404))
    }

    public static func classify(_ error: Error) -> ChannelLoadFailure {
        guard let rejection = error.chatRejection else { return .generic(nil) }
        // A connection lost on the way is not "no internet": iOS reports it on a network that
        // still stands too (`ChatRejection.sentence`). It is told as no answer, as the app's
        // vocabulary tells it (`TransportFailure` in PoppinModels).
        if rejection.isOffline, rejection.networkCode != NSURLErrorNetworkConnectionLost {
            return .offline
        }
        if rejection.isRateLimited { return .cooldown(rejection) }
        if rejection.isServerBusy { return .busy }
        if rejection.kind == .server, rejection.status == 404, !rejection.isAuthRejected {
            return .gone(rejection)
        }
        return .generic(rejection)
    }

    /// Asked with a line the server wrote for people: true when it says nothing. The app sets it
    /// once at launch to its ONE list of such lines (`FailureWhy.saidLine` in PoppinModels, which
    /// this package cannot import): an empty line, and the server's default line, which it can
    /// send on a 4xx and which says only that something broke. Called on the main thread.
    /// Unset, only an empty line says nothing.
    public static var saysNothing: (String) -> Bool = {
        $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Headline of the built-in error state.
    public var title: String {
        switch self {
        case let .cooldown(rejection):
            return Self.said(rejection.display) ?? "Messaging is temporarily paused"
        case .offline:
            // The engine's and the app's words for no network (`ChatRejection.offlineSentence`).
            return "No internet"
        case .busy:
            return "Poppin is busy right now"
        case let .gone(rejection):
            // Only when the app's handler did not pop: the backend's copy when it sent one that
            // says something, else its DM-create 404 wording, no reason given.
            return Self.said(rejection.display) ?? "This chat isn't available"
        case let .generic(rejection):
            switch Cause(rejection) {
            case .unreached:
                return "Couldn't reach Poppin"
            case let .said(line, _):
                return line
            case .unreadable, .unknown:
                return "Couldn't load this conversation"
            }
        }
    }

    /// Second line of the built-in error state; nil when the headline says it all.
    public var subtitle: String? {
        switch self {
        case let .cooldown(rejection), let .gone(rejection):
            return Self.secondLine(of: rejection)
        case .offline:
            return "Try again when you are back online."
        case .busy:
            return "Try again in a moment."
        case let .generic(rejection):
            switch Cause(rejection) {
            case .unreached:
                return "Try again in a moment."
            case let .said(_, second):
                return second
            case .unreadable:
                return "The app couldn't read the answer."
            case .unknown:
                return nil
            }
        }
    }

    /// A line the server wrote, where it says something (`saysNothing`), else nil.
    private static func said(_ line: String) -> String? {
        saysNothing(line) ? nil : line
    }

    /// A rejection's second line. It is left out with a first line that said nothing: under
    /// this state's own headline it would be the other half of the server's default (its
    /// "Contact admin" line). A rejection with no first line keeps its second.
    private static func secondLine(of rejection: ChatRejection) -> String? {
        if !rejection.display.isEmpty, said(rejection.display) == nil { return nil }
        return said(rejection.subDisplay)
    }

    /// What a `generic` failure's rejection tells of the cause, in the app's vocabulary
    /// (`FailureWhy` in PoppinModels, which this package cannot import). What it does not tell
    /// is not known, and the words for that claim no cause.
    private enum Cause {
        /// No answer came: a timeout, a host that was not reached, a connection lost on the way.
        case unreached
        /// The server's own words for people: its first line and, where it has one, its second.
        case said(String, String?)
        /// An answer came and the app could not read it.
        case unreadable
        case unknown

        init(_ rejection: ChatRejection?) {
            guard let rejection else {
                self = .unknown
                return
            }
            switch rejection.kind {
            case .offline:
                // Only a lost connection comes here as `generic` (`classify`).
                self = .unreached
            case .transport:
                // A call that was given up was not unreachable.
                self = rejection.networkCode == NSURLErrorCancelled ? .unknown : .unreached
            case .server:
                // A rejection at the door (a session that ended, a banned account) says nothing
                // of this chat, and the app answers it everywhere at once.
                if !rejection.isAuthRejected, let line = ChannelLoadFailure.said(rejection.display) {
                    self = .said(line, ChannelLoadFailure.secondLine(of: rejection))
                } else {
                    self = .unknown
                }
            case .decoding:
                self = .unreadable
            case .other:
                self = .unknown
            }
        }
    }
}
