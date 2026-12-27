import SwiftUI

/// Every measure of the library, from the size of its window.
struct FGLibraryLayout {
    let size: CGSize
    let top: CGFloat
    let leading: CGFloat
    let trailing: CGFloat
    let isLargeText: Bool
    /// The hinge of a phone that opens, in the library's points.
    let fold: FGFold?
    /// Room for the header's buttons beside the page, under the camera of a
    /// phone that opens, while it is closed.
    let rail: CGRect?
    private let usableHeight: CGFloat

    init(size: CGSize, insets: EdgeInsets, isLargeText: Bool, shape: FGScreenShape = FGScreenShape()) {
        self.size = CGSize(width: size.width + insets.leading + insets.trailing, height: size.height + insets.top + insets.bottom)
        self.isLargeText = isLargeText
        usableHeight = size.height
        top = insets.top
        let shape = shape.matching(self.size)
        fold = shape.fold
        rail = shape.rail(leading: insets.leading, trailing: insets.trailing, bottom: insets.bottom)
        if let hinge = shape.fold {
            guard !hinge.isHorizontal else {
                leading = insets.leading + 16
                trailing = insets.trailing + 16
                return
            }
            // Two pages of the same width, so both sides of the hinge match.
            let page = min(hinge.frame.minX - insets.leading, self.size.width - insets.trailing - hinge.frame.maxX) - 16 - Self.foldMargin
            leading = (hinge.frame.minX - Self.foldMargin - page).rounded()
            trailing = (self.size.width - hinge.frame.maxX - Self.foldMargin - page).rounded()
            return
        }
        let isWide = size.width >= 640 && !isLargeText
        let margin: CGFloat = isWide && size.height >= 500 ? 32 : rail != nil && size.height < 520 ? 12 : 16
        // Past a point the content stays together in the middle; on a desk's
        // big screen the shelves still get longer.
        let widest = max(1_240, min(size.width * 0.8, 1_760))
        let extra = max(0, (size.width - widest) / 2).rounded(.down)
        leading = insets.leading + margin + extra
        trailing = insets.trailing + margin + extra
    }

    /// Between the hinge and what is beside it.
    private static let foldMargin: CGFloat = 8

    /// The hinge runs down the middle: a page on each side.
    var hasPages: Bool { fold?.isHorizontal == false }
    /// The hinge runs across: the meadow fills the half above it and the
    /// shelves the one below.
    var hasDecks: Bool { fold?.isHorizontal == true && !isLargeText }
    /// Standing on a table the meadow stays put and only the shelves move.
    var keepsMeadow: Bool { hasDecks && fold?.isHalfOpen == true }
    private var pageWidth: CGFloat { fold.map { $0.frame.minX - Self.foldMargin - leading } ?? contentWidth }

    var contentWidth: CGFloat { size.width - leading - trailing }
    var isWide: Bool {
        if hasPages || hasDecks { return true }
        // With the buttons in their own column the text needs less room.
        return contentWidth >= (rail != nil && isShort ? 540 : 600) && !isLargeText
    }
    /// A phone on its side: every point of height counts.
    var isShort: Bool { size.height < 520 }
    /// The smallest phones on their side: the two columns only just fit.
    var isTight: Bool { isShort && contentWidth < 660 }
    /// The open meadow of the big screens, with its stall.
    var hasStall: Bool { isWide && !isShort && !hasDecks && !isLargeText }

    var television: FGTelevisionSize {
        if fold != nil { return hasPages ? .medium : .small }
        guard isWide, !isShort else { return .small }
        if contentWidth >= 1_100, size.height >= 900 { return .large }
        return contentWidth >= 740 ? .medium : .small
    }

    /// The title and the four buttons beside it, on one line however narrow
    /// the phone is (or its zoomed screen). The buttons come first: with huge
    /// letters on the smallest screen there is no title, which is 0.
    var header: (title: Int, button: CGFloat, gap: CGFloat) {
        if isWide, !isShort { return (3, 48, 8) }
        // The buttons are in their own column, under the camera.
        if rail != nil { return (2, 48, 8) }
        let room = isWide ? stallWidth : contentWidth
        // The title takes 142 or 74 points, and the icons grow with the text.
        let icon: CGFloat = isLargeText ? 56 : 0
        if room >= 142 + 4 * (max(48, icon) + 8) { return (2, 48, 8) }
        let free = room - 4 * (max(44, icon) + 4)
        return (free >= 142 ? 2 : free >= 74 ? 1 : 0, 44, 4)
    }

    /// The search field, on the second page with the three buttons beside it
    /// when the hinge runs down the middle.
    var searchWidth: CGFloat { hasPages ? min(264, pageWidth - 3 * (header.button + header.gap)) : 264 }

    /// The text box and the stall grow up to here.
    static let columnWidth: CGFloat = 584
    /// The house stands between the two columns when there is room.
    var columnGap: CGFloat {
        if fold != nil { return stage.text - stage.television - television.sprite.size.width * fgPixel }
        return isTight ? 12 : isShort ? 24 : min(136, max(20, contentWidth - television.sprite.size.width * fgPixel - Self.columnWidth))
    }

    /// Where the television and the text beside it start, and how wide the
    /// text is: together in the middle, or one on each page.
    var stage: (television: CGFloat, text: CGFloat, width: CGFloat) {
        let tv = television.sprite.size.width * fgPixel
        if let fold, hasPages {
            let start = ((fold.frame.minX - tv) / 2 / fgPixel).rounded() * fgPixel
            return (start, fold.frame.maxX + Self.foldMargin, pageWidth)
        }
        if fold != nil { return (leading - 6, leading - 6 + tv + 14, contentWidth - tv - 8) }
        let width = min(Self.columnWidth, contentWidth - tv - columnGap)
        let start = leading + (contentWidth - tv - columnGap - width) / 2
        return (start, start + tv + columnGap, width)
    }

    /// Open sky between the header and the television.
    var skyGap: CGFloat {
        if hasDecks, let fold {
            // The television stands on the edge of the hinge.
            return max(0, (fold.frame.minY - top - 58 - television.sprite.size.height * fgPixel).rounded(.down))
        }
        if isWide { return min(60, max(hasPages ? 4 : 16, (size.height - 700) / 4)) }
        // Enough for the big button to stay in sight on small phones.
        return min(96, max(12, usableHeight - 580 - 2 * (stageRoom - 16))).rounded()
    }

    /// Grass between an upright phone's television and the text box: with
    /// room to spare, whoever sits there shows whole.
    var stageRoom: CGFloat { min(42, max(16, (usableHeight - 620) / 4)).rounded() }

    // MARK: Shelves

    var columnSpacing: CGFloat { isWide && fold == nil ? 28 : 14 }
    /// How many cartridges go before the hinge, when it cuts the shelves.
    private var columnsPerPage: Int? {
        guard hasPages else { return nil }
        return isLargeText ? 1 : max(2, Int((pageWidth + columnSpacing) / (100 + columnSpacing)))
    }
    /// The extra room before a cartridge: the hinge falls between two.
    func gap(before column: Int) -> CGFloat {
        guard let columnsPerPage, column == columnsPerPage else { return 0 }
        let used = CGFloat(columnsPerPage) * (cell + columnSpacing)
        return contentWidth - pageWidth - used
    }
    var columns: Int {
        if let columnsPerPage { return columnsPerPage * 2 }
        if isLargeText { return size.width >= 640 ? 3 : 2 }
        let wanted: CGFloat = 112
        return max(3, Int((contentWidth + columnSpacing) / (wanted + columnSpacing)))
    }
    /// An even number of points, so the drawing stays on its grid.
    var cartridge: CGFloat { cell - 4 }
    /// The cartridge with its outline.
    var cell: CGFloat {
        if let columnsPerPage {
            let free = pageWidth - CGFloat(columnsPerPage - 1) * columnSpacing
            return min(isLargeText ? 200 : 128, (free / CGFloat(columnsPerPage) / 2).rounded(.down) * 2)
        }
        let free = contentWidth - CGFloat(columns - 1) * columnSpacing
        return min(isLargeText ? 200 : 128, (free / CGFloat(columns) / 2).rounded(.down) * 2)
    }

    var stallSlots: Int { stallWidth >= 500 ? 4 : 3 }
    var stallWidth: CGFloat { stage.width }
    var stallCartridge: CGFloat {
        min(116, ((stallWidth - 40 - CGFloat(stallSlots - 1) * 14) / CGFloat(stallSlots) / 2).rounded(.down) * 2 - 2)
    }
}
