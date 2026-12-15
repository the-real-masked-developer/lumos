import Foundation

/// Mode d'entraînement du mode Pro.
enum DriveMode: String, CaseIterable, Identifiable {
    case single
    case burst
    case bracket
    case stack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .single: return "Vue par vue"
        case .burst: return "Rafale"
        case .bracket: return "Bracketing"
        case .stack: return "Empilement"
        }
    }

    var symbol: String {
        switch self {
        case .single: return "square"
        case .burst: return "square.stack.3d.down.right"
        case .bracket: return "plusminus"
        case .stack: return "square.stack.3d.up"
        }
    }
}

/// Préréglages de scène du mode Pro.
enum ProScene: String, CaseIterable, Identifiable {
    case manual
    case astro
    case night
    case portrait
    case landscape
    case sport
    case macro

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: return "Manuel"
        case .astro: return "Astro"
        case .night: return "Nuit"
        case .portrait: return "Portrait"
        case .landscape: return "Paysage"
        case .sport: return "Sport"
        case .macro: return "Macro"
        }
    }

    var symbol: String {
        switch self {
        case .manual: return "slider.horizontal.3"
        case .astro: return "sparkles"
        case .night: return "moon.stars"
        case .portrait: return "person.crop.circle"
        case .landscape: return "mountain.2"
        case .sport: return "figure.run"
        case .macro: return "camera.macro"
        }
    }

    /// Conseil affiché lors de la sélection de la scène.
    var tip: String {
        switch self {
        case .manual:
            return "Tous les réglages sont libres. Touchez une valeur pour la régler, « A » pour la rendre automatique."
        case .astro:
            return "Trépied obligatoire. Mise au point à l'infini, poses longues RAW empilées en un DNG à faible bruit. Laissez le retardateur éviter le bougé."
        case .night:
            return "À main levée : plusieurs poses RAW courtes, alignées puis fusionnées en un DNG. Restez immobile pendant la capture."
        case .portrait:
            return "Téléobjectif et RAW+HEIF. Une version avec arrière-plan flou est enregistrée en plus de l'original."
        case .landscape:
            return "ISO minimal pour la meilleure dynamique, RAW pleine définition, grille et niveau. Passez en bracketing pour fusionner en HDR dans Lightroom."
        case .sport:
            return "Vitesse d'au moins 1/1000 s, autofocus continu. Maintenez le déclencheur pour la rafale."
        case .macro:
            return "Ultra grand-angle en mise au point rapprochée et surlignage de netteté. Approchez-vous à quelques centimètres."
        }
    }
}
