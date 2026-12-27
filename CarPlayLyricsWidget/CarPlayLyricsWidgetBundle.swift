import WidgetKit
import SwiftUI

@main
struct CarPlayLyricsWidgetBundle: WidgetBundle {
    var body: some Widget {
        LyricsLiveActivity()
        LyricsWidget()
    }
}
