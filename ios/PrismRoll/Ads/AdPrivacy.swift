import UserMessagingPlatform

/// UMP owns the consent state. Checking it never opens a form.
struct AdPrivacy {
    enum Form { case consent, options }

    let refresh: @MainActor () async throws -> Void
    let currentForm: @MainActor () -> Form?
    let present: @MainActor (Form) async throws -> Void
    let canRequestAds: @MainActor () -> Bool

    static let google = AdPrivacy(
        refresh: {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters())
        },
        currentForm: {
            let information = ConsentInformation.shared
            if information.consentStatus == .required { return .consent }
            return information.privacyOptionsRequirementStatus == .required ? .options : nil
        },
        present: { form in
            switch form {
            case .consent: try await ConsentForm.loadAndPresentIfRequired(from: nil)
            case .options: try await ConsentForm.presentPrivacyOptionsForm(from: nil)
            }
        },
        canRequestAds: { ConsentInformation.shared.canRequestAds }
    )
}
