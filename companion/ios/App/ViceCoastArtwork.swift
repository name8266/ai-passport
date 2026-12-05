import SwiftUI

struct ViceCoastArtwork: View {
    var body: some View {
        GeometryReader { geo in
            Image("CoastAfterDark")
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width:geo.size.width,height:geo.size.height)
                .overlay {
                    LinearGradient(colors:[ViceAtmosphere.shadow.opacity(0.48),.clear,
                                           ViceAtmosphere.shadow.opacity(0.08),ViceAtmosphere.shadow.opacity(0.36)],
                                   startPoint:.topLeading,endPoint:.bottomTrailing)
                }
                .clipped()
        }
        .background(ViceAtmosphere.map)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
