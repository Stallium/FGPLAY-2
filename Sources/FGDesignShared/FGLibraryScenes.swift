import PlayerCore
import SwiftUI

// What stands around the television of the library, for every window size.

extension FGValleySketch {
    /// The valley around a television in the middle, whose top is given.
    static func narrow(
        _ hour: AppLandscape, _ width: Int, _ height: Int, television: Int, middle: Int? = nil, housesOnTheRight: Bool = false
    ) -> FGValleySketch {
        let horizon = television + 1, middle = middle ?? width / 2
        let house = middle + (housesOnTheRight ? 6 : -94), tree = middle + (housesOnTheRight ? -88 : 56)
        return FGValleySketch(
            hour: hour, width: width, height: height, horizon: horizon, meadow: horizon + 56,
            far: [
                .init(.path, x: house + 28, bottom: horizon + 78),
                .init(.smoke, x: house + 46, bottom: horizon - 45),
                .init(.house, x: house, bottom: horizon + 18),
                .init(.pine, x: house + 66, bottom: horizon + 17),
                .init(.pineSmall, x: house + 81, bottom: horizon + 16),
                .init(.tree, x: tree, bottom: horizon + 27),
            ],
            near: [
                .init(.fence, x: middle - 104, bottom: horizon + 64),
                .init(.bush, x: middle + 70, bottom: horizon + 62),
            ]
        )
    }
}

extension FGLibraryLayout {
    /// Where the valley's lines and houses go, in drawing pixels.
    func sketch(_ hour: AppLandscape, _ width: Int, _ height: Int, isSearching: Bool, hasStall: Bool) -> FGValleySketch {
        let sky = Int(top / fgPixel)
        if isSearching {
            return FGValleySketch(hour: hour, width: width, height: height, horizon: sky + 40, meadow: sky + 52)
        }
        guard isWide else {
            // With the buttons in their own column the sky is lower: the house
            // stands clear of the title.
            return .narrow(hour, width, height, television: sky + 29 + Int(skyGap / fgPixel),
                           middle: Int((leading + contentWidth / 2) / fgPixel), housesOnTheRight: rail != nil)
        }
        let tv = television.sprite.size, stage = stage
        let gap = columnGap / fgPixel, right = stage.width / fgPixel
        let left = Int(stage.television / fgPixel), tvRight = left + Int(tv.width)
        let tvTop = sky + (isShort ? 4 : 32 + Int(skyGap / fgPixel))
        let horizon = tvTop + (isShort ? 30 : 42), end = tvRight + Int(gap + right)
        if isShort {
            return FGValleySketch(
                hour: hour, width: width, height: height, horizon: horizon, meadow: horizon + 40,
                far: [
                    .init(.pineTall, x: left - 34, bottom: horizon + 28),
                    .init(.pine, x: left - 8, bottom: horizon + 24),
                    .init(.pine, x: end - 6, bottom: horizon + 24),
                    .init(.pineTall, x: end + 14, bottom: horizon + 30),
                ]
            )
        }
        if hasDecks {
            // The upper half of an open phone: the house over the text box.
            let house = end - 78
            return FGValleySketch(
                hour: hour, width: width, height: height, horizon: horizon, meadow: horizon + 56,
                far: [
                    .init(.pine, x: tvRight + 6, bottom: horizon + 22),
                    .init(.pineSmall, x: tvRight + 24, bottom: horizon + 18),
                    .init(.path, x: house + 28, bottom: horizon + 78),
                    .init(.smoke, x: house + 46, bottom: horizon - 45),
                    .init(.house, x: house, bottom: horizon + 18),
                    .init(.tree, x: end - 12, bottom: horizon + 26),
                ]
            )
        }
        var far: [FGValleySketch.Placed] = [
            .init(.pineTall, x: left - 34, bottom: horizon + 28),
            .init(.pine, x: left - 8, bottom: horizon + 24),
        ]
        var near: [FGValleySketch.Placed] = [
            .init(.fence, x: left - 38, bottom: horizon + 74),
            .init(.bush, x: tvRight + 6, bottom: horizon + 108),
            .init(.signpost, x: tvRight + 12, bottom: horizon + 148),
        ]
        if gap >= 60 {
            let house = tvRight + (Int(gap) - 66) / 2
            far += [
                .init(.path, x: house + 28, bottom: horizon + 78),
                .init(.smoke, x: house + 48, bottom: horizon - 45),
                .init(.house, x: house, bottom: horizon + 18),
            ]
        }
        if hasStall {
            far += [.init(.tree, x: end - 38, bottom: horizon + 22), .init(.pine, x: end - 4, bottom: horizon + 26)]
            near.append(.init(.bush, x: end - 8, bottom: horizon + 92))
        } else {
            // Nobody at the stall: a camp fills the meadow instead.
            far += [.init(.pineTall, x: end - 20, bottom: horizon + 30), .init(.pine, x: end + 6, bottom: horizon + 26)]
            near += [
                .init(.tent, x: end - 104, bottom: horizon + 142),
                .init(.fire, x: end - 146, bottom: horizon + 152),
            ]
        }
        return FGValleySketch(
            hour: hour, width: width, height: height, horizon: horizon, meadow: horizon + 64, far: far, near: near
        )
    }
}
