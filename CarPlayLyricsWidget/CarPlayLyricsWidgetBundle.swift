import WidgetKit
import SwiftUI

@main
struct CarPlayLyricsWidgetBundle: WidgetBundle {
    var body: some Widget {
        LyricsLiveActivity()
        // Two widgets, one snapshot, one planned timeline — Current shows
        // lines[i], Next shows lines[i+1] and lines[i+2] (spec 1).
        LyricsWidget()
        LyricsNextWidget()
    }
}
