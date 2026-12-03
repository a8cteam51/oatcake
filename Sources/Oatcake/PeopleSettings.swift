import OatcakeCore
import SwiftUI

/// Settings › People: whether photos and profiles are fetched from Gravatar for the people with an
/// email address. The people themselves are on the People page in the main window (PeopleView).
struct PeopleSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.config.gravatarPhotos }, set: { on in model.saveConfig(with(model.config) { $0.gravatarPhotos = on }) })) {
                Text("Show photos and profiles from Gravatar")
                Text("For each person with an email address, from a calendar invite or saved with their voice, Oatcake asks Gravatar for their photo and public profile, sending a scrambled form (SHA-256) of the address. Gravatar also sees this Mac’s internet address and when it asked. Nothing from your calls is sent. Turned off, nothing is sent and what was fetched is deleted.")
            }
        } footer: {
            Text("Oatcake keeps someone’s email address with their voice when you confirm it on a call whose calendar invite lists them under that name, or when you add it from the ⋯ menu beside them on the People page, which also changes or removes it. The address itself stays on this Mac: Gravatar is sent only its scrambled form.")
                .settingsHint()
        }
        Section {
            LabeledContent {
                // In the main window, which comes forward.
                Button("Show People") {
                    model.showWindow()
                    model.selection = .people
                }
            } label: {
                Text("People")
                Text("Everyone in your saved meetings, and the voices Oatcake recognises, are on the People page in the main window. Rename, merge or forget a voice, or choose someone’s colour, from the ⋯ menu beside them there.")
            }
        }
    }
}
