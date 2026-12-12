import AppIntents
import CoreLocation
import SwiftUI      // brings in the _AppIntents_SwiftUI overlay so `.result(dialog:view:)` resolves
import SurfShared

/// The verb: fetch conditions for the nearest breaks and tell the user the best
/// one right now. Thin adapter — fetch + rank loop reuses SurfShared exactly as
/// the app does (SurfSpotFinder → ForecastService → ConditionsCalculator).
struct FindBestBreakIntent: AppIntent {
    static var title: LocalizedStringResource = "Find Best Surf Break"
    static var description = IntentDescription("Tells you the best nearby surf break right now.")

    // Hands-free spoken answer; do not bounce into the app.
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        // 1. Location — App Intents grants a one-shot request. Reuse SurfShared's
        //    LocationManager async one-shot (same call the app's view model makes).
        let loc = try await currentLocation()

        // 2. Nearest spots
        let nearby = SurfSpotFinder().findNearest(to: loc, count: 5)
        guard !nearby.isEmpty else {
            throw SurfIntentError.noNearbyBreaks
        }

        // 3. Fetch + rate each
        let service = ForecastService()
        var ranked: [(NearbySpot, Rating)] = []
        for ns in nearby {
            if let cond = try? await service.fetchConditions(
                latitude: ns.spot.latitude, longitude: ns.spot.longitude,
                idealWindBearing: ns.spot.idealWindBearing) {
                let r = ConditionsCalculator.overallRating(
                    conditions: cond, idealWindBearing: ns.spot.idealWindBearing)
                ranked.append((ns, r))
            }
        }
        guard !ranked.isEmpty else {
            throw SurfIntentError.noConditions
        }

        // 4. Best = rating weighed against distance, same rule as the app
        ranked.sort { ConditionsCalculator.ranksAbove($0.1, $0.0.distanceKm, $1.1, $1.0.distanceKm) }
        let best = ranked[0]
        let label = ratingWord(best.1)

        let entities = ranked.map { (ns, r) in
            SurfBreakEntity(id: ns.spot.id, name: ns.spot.name, ratingLabel: ratingWord(r))
        }

        // Gate the named answer behind Pro — mirrors the on-screen blur, so free
        // users can't bypass the paywall via Siri. Free hears a teaser; Pro hears
        // the actual break + sees the unredacted ranked snippet.
        let isPro = await ProAccess.isPro()
        let spoken: String
        if isPro {
            spoken = "\(best.0.spot.name) is your best bet right now — conditions are \(label), \(best.0.formattedDistance)."
        } else {
            spoken = "Your best bet right now is a \(label) break, \(best.0.formattedDistance). Open Surf Pick to see which break it is and get directions."
        }

        return .result(
            dialog: IntentDialog(stringLiteral: spoken),
            view: BreakRankingSnippet(breaks: entities, revealed: isPro)
        )
    }

    private func ratingWord(_ r: Rating) -> String {
        switch r {
        case .good: return "good"
        case .ok:   return "ok"
        case .poor: return "poor"
        }
    }

    // VERIFY (resolved): SurfShared.LocationManager already exposes an async
    // one-shot — `requestLocation(forceFresh:) async throws -> CLLocation` — which
    // wraps CLLocationManager.requestLocation() in a continuation with an 8s
    // timeout. No need to hand-roll a continuation or Apple's IntentLocation API,
    // and no background location is added. This is the exact call the app's view
    // model makes (RankedSurfViewModel).
    private func currentLocation() async throws -> CLLocation {
        try await LocationManager().requestLocation()
    }
}

/// Spoken failure messages. Returned as thrown errors (not dialog-only results)
/// so the intent's success return type stays `…& ShowsSnippetView`; Siri speaks
/// the localizedStringResource.
enum SurfIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noNearbyBreaks
    case noConditions

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noNearbyBreaks:
            return "I couldn't find any surf breaks near you."
        case .noConditions:
            return "I found breaks nearby but couldn't load conditions right now."
        }
    }
}
