import SwiftUI

struct SecretTypeMenuLabel: View {
    let type: SecretType

    var body: some View {
        Label { Text(type.singular) } icon: { Image(nsImage: type.menuIcon) }
    }
}
