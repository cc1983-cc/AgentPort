import SwiftUI

// No controls or bindings to transfer state. The canvas owns its playback clock.
struct MotionDeck:View {
    @ObservedObject var m:Model
    var body:some View {
        VStack(spacing:10) {
            Divider().padding(.horizontal,25)
            #if UI_TEST
            MotionView(mode:m.previewMode,previewPhase:m.motionPhase)
                .frame(width:240,height:107)
            #else
            MotionView(mode:.direct,previewPhase:m.motionPhase,automatic:true)
                .frame(width:240,height:107)
            #endif
        }.padding(.bottom,17).frame(width:252).allowsHitTesting(false).accessibilityHidden(true)
    }
}
