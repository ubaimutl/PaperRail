#import "PDStripSpace.h"
#import <math.h>

static const double kAccordionPeek = 36.0;
static const double kStackMinHeight = 150.0;
static const double kPositionEpsilon = 0.35;
static const double kVelocityEpsilon = 1.5;

@implementation PDStripColumn

- (instancetype)init {
    self = [super init];
    if (self) {
        _windows = [NSMutableArray array];
        _rowWeights = [NSMutableArray array];
        _width = 800.0;
        _activeRow = 0;
    }
    return self;
}

- (void)ensureRowWeightsMatchWindowCount {
    NSUInteger n = _windows.count;
    if (n == 0) {
        [_rowWeights removeAllObjects];
        return;
    }
    if (_rowWeights.count != n) {
        [self resetEqualRowWeights];
        return;
    }
    double sum = 0.0;
    for (NSNumber *w in _rowWeights) {
        sum += fmax(0.05, w.doubleValue);
    }
    if (sum <= 0.001) {
        [self resetEqualRowWeights];
        return;
    }
    for (NSUInteger i = 0; i < n; i++) {
        _rowWeights[i] = @(fmax(0.05, _rowWeights[i].doubleValue) / sum);
    }
}

- (void)resetEqualRowWeights {
    [_rowWeights removeAllObjects];
    NSUInteger n = _windows.count;
    if (n == 0) return;
    double share = 1.0 / (double)n;
    for (NSUInteger i = 0; i < n; i++) {
        [_rowWeights addObject:@(share)];
    }
}

- (double)heightShareForRow:(NSInteger)row {
    [self ensureRowWeightsMatchWindowCount];
    if (row < 0 || row >= (NSInteger)_rowWeights.count) return 1.0;
    return _rowWeights[row].doubleValue;
}

- (void)setHeightShare:(double)fraction forRow:(NSInteger)row {
    [self ensureRowWeightsMatchWindowCount];
    NSInteger n = (NSInteger)_windows.count;
    if (n <= 1 || row < 0 || row >= n) return;

    double minOther = 0.12 * (double)(n - 1);
    double clamped = fmax(0.15, fmin(1.0 - minOther, fraction));
    double remaining = fmax(0.05, 1.0 - clamped);

    double otherSum = 0.0;
    for (NSInteger i = 0; i < n; i++) {
        if (i != row) otherSum += fmax(0.05, _rowWeights[i].doubleValue);
    }

    _rowWeights[row] = @(clamped);
    for (NSInteger i = 0; i < n; i++) {
        if (i == row) continue;
        double share = (otherSum > 0.001)
            ? (remaining * (fmax(0.05, _rowWeights[i].doubleValue) / otherSum))
            : (remaining / (double)(n - 1));
        _rowWeights[i] = @(share);
    }
}

@end

@implementation PDStripSpace {
    BOOL _needsPositionCommit;
    double _easeStartViewportSlope;
}

- (instancetype)initWithSpaceID:(uint64_t)spaceID {
    self = [super init];
    if (self) {
        _spaceID = spaceID;
        _columns = [NSMutableArray array];
        _focusMode = PDFocusModeDefault;
    }
    return self;
}

+ (CGRect)canvasForDisplay:(PDDisplayInfo *)display config:(PDConfig *)config {
    CGRect vf = display.cgVisibleFrame;
    double x = vf.origin.x + config.outerGapLeft;
    double y = vf.origin.y + config.outerGapTop;
    double w = fmax(200.0, vf.size.width - config.outerGapLeft - config.outerGapRight);
    double h = fmax(160.0, vf.size.height - config.outerGapTop - config.outerGapBottom);
    return CGRectMake(x, y, w, h);
}

- (nullable PDManagedWindow *)windowWithID:(CGWindowID)wid outCol:(nullable NSInteger *)outCol outRow:(nullable NSInteger *)outRow {
    for (NSInteger c = 0; c < (NSInteger)_columns.count; c++) {
        PDStripColumn *col = _columns[c];
        for (NSInteger r = 0; r < (NSInteger)col.windows.count; r++) {
            PDManagedWindow *w = col.windows[r];
            if (w.windowID == wid) {
                if (outCol) *outCol = c;
                if (outRow) *outRow = r;
                return w;
            }
        }
    }
    return nil;
}

- (BOOL)containsWindowID:(CGWindowID)wid {
    return [self windowWithID:wid outCol:nil outRow:nil] != nil;
}

- (NSInteger)totalWindowCount {
    NSInteger n = 0;
    for (PDStripColumn *col in _columns) {
        n += (NSInteger)col.windows.count;
    }
    return n;
}

- (double)totalStripWidthWithConfig:(PDConfig *)config {
    (void)config;
    if (_columns.count == 0) return 0.0;
    PDStripColumn *last = _columns.lastObject;
    return last.stripX + last.width;
}

- (nullable PDManagedWindow *)mostRecentlyFocusedWindowInColumn:(PDStripColumn *)col {
    if (!col || col.windows.count == 0) return nil;
    if (col.isStacked) {
        NSInteger ar = MAX(0, MIN(col.activeRow, (NSInteger)col.windows.count - 1));
        return col.windows[ar];
    }
    PDManagedWindow *best = col.windows[0];
    for (PDManagedWindow *w in col.windows) {
        if (w.lastFocusedTimestamp > best.lastFocusedTimestamp) {
            best = w;
        }
    }
    return best;
}

- (void)recomputeStripGeometryWithConfig:(PDConfig *)config snapDisplayX:(BOOL)snap {
    _needsPositionCommit = YES;
    double x = 0.0;
    double gap = fmax(0.0, config.innerGap);
    for (PDStripColumn *col in _columns) {
        [col ensureRowWeightsMatchWindowCount];
        BOOL targetChanged = (fabs(col.stripX - x) > kPositionEpsilon);
        col.stripX = x;
        if (snap || !col.hasInitializedDisplayX) {
            col.displayStripX = x;
            col.stripVelocityX = 0.0;
            col.easeDuration = 0.0;
            col.hasInitializedDisplayX = YES;
        } else if (targetChanged) {

            col.easeDuration = 0.0;
        }
        x += col.width + gap;
    }
}

- (void)insertWindow:(PDManagedWindow *)win config:(PDConfig *)config display:(PDDisplayInfo *)display {
    if ([self containsWindowID:win.windowID]) return;

    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    if (CGRectIsEmpty(win.untiledFrame) && !CGRectIsEmpty(win.cachedFrame)) {
        win.untiledFrame = win.cachedFrame;
    }
    double nativeWidth = win.cachedFrame.size.width;
    double gap = fmax(0.0, config.innerGap);
    double ratio = fmax(0.15, fmin(1.0, config.defaultWindowWidth));

    double colW = fmin(canvas.size.width, ratio * (canvas.size.width + gap) - gap);
    if (config.defaultWindowWidth <= 0.05) {
        colW = isfinite(nativeWidth) && nativeWidth > 0
            ? fmax(50.0, fmin(canvas.size.width, nativeWidth))
            : (canvas.size.width - gap) * 0.5;
    }
    colW = round(fmax(50.0, colW));

    NSInteger focusedCol = -1;
    NSInteger focusedRow = -1;
    if (_focusedWindowID != kCGNullWindowID) {
        [self windowWithID:_focusedWindowID outCol:&focusedCol outRow:&focusedRow];
    }

    if ((config.placementMode == PDPlacementBelowFocused || config.placementMode == PDPlacementAboveFocused) &&
        focusedCol >= 0 && focusedCol < (NSInteger)_columns.count && _hasInitializedViewport) {
        PDStripColumn *col = _columns[focusedCol];
        NSInteger insertRow = (config.placementMode == PDPlacementBelowFocused)
            ? MIN((NSInteger)col.windows.count, focusedRow + 1)
            : MAX(0, focusedRow);
        [col.windows insertObject:win atIndex:insertRow];
        [col resetEqualRowWeights];
        if (col.isStacked) {
            col.activeRow = insertRow;
            col.needsStackRaise = YES;
        }
        [self recomputeStripGeometryWithConfig:config snapDisplayX:NO];
        return;
    }

    PDStripColumn *newCol = [[PDStripColumn alloc] init];
    newCol.width = colW;
    [newCol.windows addObject:win];
    [newCol resetEqualRowWeights];

    NSInteger insertIndex = (NSInteger)_columns.count;

    switch (config.placementMode) {
        case PDPlacementRightOfFocused:
        case PDPlacementBelowFocused:
        case PDPlacementAboveFocused:
            if (focusedCol >= 0) {
                insertIndex = focusedCol + 1;
            } else {

                double winCenterX = CGRectGetMidX(win.cachedFrame);
                insertIndex = (NSInteger)_columns.count;
                for (NSInteger c = 0; c < (NSInteger)_columns.count; c++) {
                    PDManagedWindow *first = _columns[c].windows.firstObject;
                    if (first && winCenterX < CGRectGetMidX(first.cachedFrame)) {
                        insertIndex = c;
                        break;
                    }
                }
            }
            break;
        case PDPlacementLeftOfFocused:
            insertIndex = (focusedCol >= 0) ? focusedCol : 0;
            break;
        case PDPlacementStartOfStrip:
            insertIndex = 0;
            break;
        case PDPlacementEndOfStrip:
            insertIndex = (NSInteger)_columns.count;
            break;
    }

    if (insertIndex < 0) insertIndex = 0;
    if (insertIndex > (NSInteger)_columns.count) insertIndex = (NSInteger)_columns.count;

    NSInteger prevCount = (NSInteger)_columns.count;
    BOOL isFirstInit = !_hasInitializedViewport;

    if (prevCount > 0 && !isFirstInit) {
        if (insertIndex == prevCount) {
            PDStripColumn *prev = _columns[prevCount - 1];
            newCol.displayStripX = prev.displayStripX + prev.width + gap + 48.0;
            newCol.hasInitializedDisplayX = YES;
        } else if (insertIndex == 0) {
            newCol.displayStripX = _columns[0].displayStripX - colW - gap - 48.0;
            newCol.hasInitializedDisplayX = YES;
        }

    }

    [_columns insertObject:newCol atIndex:insertIndex];
    [self recomputeStripGeometryWithConfig:config snapDisplayX:isFirstInit];

    if (isFirstInit) {
        if (!_hasCustomFocusMode) {
            _focusMode = config.defaultFocusMode;
        }
        double totalW = [self totalStripWidthWithConfig:config];
        if (config.autoCenterNarrowStrip && totalW < canvas.size.width) {

            double centered = round(-(canvas.size.width - totalW) * 0.5);
            _viewportX = centered;
            _targetViewportX = centered;
        } else {
            _viewportX = 0.0;
            _targetViewportX = 0.0;
        }
        _hasInitializedViewport = YES;
    }
}

- (nullable PDManagedWindow *)removeWindowID:(CGWindowID)wid {
    NSInteger colIdx = -1, rowIdx = -1;
    PDManagedWindow *removed = [self windowWithID:wid outCol:&colIdx outRow:&rowIdx];
    if (!removed || colIdx < 0 || rowIdx < 0) return nil;

    PDStripColumn *col = _columns[colIdx];
    PDManagedWindow *prevWin = nil;
    PDManagedWindow *nextWin = nil;

    if (rowIdx > 0) {
        prevWin = col.windows[rowIdx - 1];
    } else if (colIdx > 0) {
        prevWin = [self mostRecentlyFocusedWindowInColumn:_columns[colIdx - 1]];
    }

    if (rowIdx + 1 < (NSInteger)col.windows.count) {
        nextWin = col.windows[rowIdx + 1];
    } else if (colIdx + 1 < (NSInteger)_columns.count) {
        nextWin = [self mostRecentlyFocusedWindowInColumn:_columns[colIdx + 1]];
    }

    PDManagedWindow *nextFocus = nil;
    if (prevWin && nextWin) {

        nextFocus = (nextWin.lastFocusedTimestamp > prevWin.lastFocusedTimestamp) ? nextWin : prevWin;
    } else {
        nextFocus = prevWin ?: nextWin;
    }

    if (col.isStacked && rowIdx <= col.activeRow) {
        col.activeRow = MAX(0, col.activeRow - 1);
    }
    [col.windows removeObjectAtIndex:rowIdx];
    if (rowIdx < (NSInteger)col.rowWeights.count) {
        [col.rowWeights removeObjectAtIndex:rowIdx];
    }

    if (col.windows.count > 0) {
        [col ensureRowWeightsMatchWindowCount];
    } else {
        [_columns removeObjectAtIndex:colIdx];
    }

    if (_focusedWindowID == wid) {
        _focusedWindowID = nextFocus ? nextFocus.windowID : kCGNullWindowID;
    }
    return nextFocus;
}

- (void)restoreLayoutFromSpace:(PDStripSpace *)savedSpace display:(PDDisplayInfo *)display config:(PDConfig *)config {
    double canvasWidth = [PDStripSpace canvasForDisplay:display config:config].size.width;
    NSMutableArray<PDStripColumn *> *restored = [NSMutableArray array];
    CGWindowID priorFocus = _focusedWindowID;
    for (PDStripColumn *oldColumn in savedSpace.columns) {
        PDStripColumn *column = [[PDStripColumn alloc] init];
        column.width = oldColumn.width;
        column.isStacked = oldColumn.isStacked;
        for (NSUInteger row = 0; row < oldColumn.windows.count; row++) {
            PDManagedWindow *previous = oldColumn.windows[row];
            PDManagedWindow *live = [self windowWithID:previous.windowID outCol:nil outRow:nil];
            if (!live || live.pid != previous.pid) continue;

            if (!CGRectIsEmpty(previous.untiledFrame) && !CGRectIsEmpty(live.untiledFrame) &&
                fabs(live.untiledFrame.size.width - previous.untiledFrame.size.width) > 4.0) {

                column.width = live.untiledFrame.size.width;
            }
            if (row == (NSUInteger)oldColumn.activeRow) column.activeRow = (NSInteger)column.windows.count;
            [column.windows addObject:live];
            if (row < oldColumn.rowWeights.count) [column.rowWeights addObject:oldColumn.rowWeights[row]];
            [self removeWindowID:live.windowID];
        }
        if (column.windows.count == 0) continue;
        column.width = round(fmax(50.0, fmin(canvasWidth, column.width)));
        [column ensureRowWeightsMatchWindowCount];
        column.needsStackRaise = column.isStacked;
        [restored addObject:column];
    }
    if (restored.count == 0) return;

    [restored addObjectsFromArray:_columns];
    _columns = restored;
    _focusedWindowID = [self containsWindowID:savedSpace.focusedWindowID] ? savedSpace.focusedWindowID : priorFocus;
    _focusMode = savedSpace.focusMode;
    _hasCustomFocusMode = savedSpace.hasCustomFocusMode;
    _unfocusEdgeHint = savedSpace.unfocusEdgeHint;
    _viewportX = savedSpace.viewportX;
    _targetViewportX = _viewportX;
    _viewportVelocity = 0.0;
    _easeDuration = 0.0;
}

- (BOOL)detachWindowID:(CGWindowID)wid atColumnBoundary:(NSInteger)boundary {
    NSInteger sourceIndex;
    PDManagedWindow *window = [self windowWithID:wid outCol:&sourceIndex outRow:nil];
    if (!window || boundary < 0 || boundary > (NSInteger)_columns.count) return NO;
    PDStripColumn *source = _columns[sourceIndex];
    if (source.windows.count == 1) {
        NSInteger destination = boundary - (sourceIndex < boundary);
        if (destination == sourceIndex) return NO;
        [_columns removeObjectAtIndex:sourceIndex];
        [_columns insertObject:source atIndex:destination];
    } else {
        [self removeWindowID:wid];
        source.needsResize = YES;
        source.needsStackRaise = source.isStacked;
        PDStripColumn *column = [[PDStripColumn alloc] init];
        column.width = source.width;
        column.displayStripX = source.displayStripX;
        column.hasInitializedDisplayX = YES;
        column.needsResize = YES;
        [column.windows addObject:window];
        [column resetEqualRowWeights];
        [_columns insertObject:column atIndex:boundary];
    }
    _focusedWindowID = wid;
    return YES;
}

- (BOOL)resizeRowOfWindowID:(CGWindowID)wid fromFrame:(CGRect)expected toFrame:(CGRect)actual availableHeight:(double)height {
    NSInteger columnIndex, row;
    if (![self windowWithID:wid outCol:&columnIndex outRow:&row] || height <= 0) return NO;
    PDStripColumn *column = _columns[columnIndex];
    NSInteger count = column.windows.count;
    double heightDelta = actual.size.height - expected.size.height;
    if (column.isStacked || count < 2 || fabs(heightDelta) < 3) return NO;

    double topDelta = CGRectGetMinY(actual) - CGRectGetMinY(expected);
    double bottomDelta = CGRectGetMaxY(actual) - CGRectGetMaxY(expected);
    BOOL topEdge = fabs(topDelta) > fabs(bottomDelta);
    NSInteger neighbor = row + (topEdge ? -1 : 1);
    // Outer edges are pinned to the canvas. Transfer space from the adjacent inner row.
    if (neighbor < 0 || neighbor >= count) neighbor = row + (topEdge ? 1 : -1);
    [column ensureRowWeightsMatchWindowCount];
    double pairShare = column.rowWeights[row].doubleValue + column.rowWeights[neighbor].doubleValue;
    double minimum = fmin(pairShare / 2.0, fmax(80.0 / height, 0.05));
    double share = fmin(pairShare - minimum, fmax(minimum, (expected.size.height + heightDelta) / height));
    column.rowWeights[row] = @(share);
    column.rowWeights[neighbor] = @(pairShare - share);
    column.needsResize = YES;
    return YES;
}

- (BOOL)tileWindowID:(CGWindowID)wid besideRowOfWindowID:(CGWindowID)targetID below:(BOOL)below {
    NSInteger sourceCol, sourceRow, targetCol, targetRow;
    PDManagedWindow *win = [self windowWithID:wid outCol:&sourceCol outRow:&sourceRow];
    if (!win || wid == targetID || ![self windowWithID:targetID outCol:&targetCol outRow:&targetRow]) return NO;

    PDStripColumn *source = _columns[sourceCol];
    PDStripColumn *target = _columns[targetCol];
    NSInteger insertAt = targetRow + (below ? 1 : 0);
    if (source == target) {
        if (sourceRow < insertAt) insertAt--;
        if (sourceRow == insertAt && !source.isStacked) return NO;
        [source ensureRowWeightsMatchWindowCount];
        NSNumber *share = source.rowWeights[sourceRow];
        [source.windows removeObjectAtIndex:sourceRow];
        [source.rowWeights removeObjectAtIndex:sourceRow];
        [source.windows insertObject:win atIndex:insertAt];
        [source.rowWeights insertObject:share atIndex:insertAt];
    } else {
        [self removeWindowID:wid];
        source.needsResize = YES;
        source.needsStackRaise = source.isStacked;
        [target ensureRowWeightsMatchWindowCount];
        double share = target.rowWeights[targetRow].doubleValue / 2.0;
        target.rowWeights[targetRow] = @(share);
        [target.windows insertObject:win atIndex:insertAt];
        [target.rowWeights insertObject:@(share) atIndex:insertAt];
    }
    target.isStacked = NO;
    target.activeRow = insertAt;
    target.needsResize = YES;
    _focusedWindowID = wid;
    return YES;
}

- (BOOL)reorderWindowID:(CGWindowID)windowID direction:(PDDirection)direction config:(PDConfig *)config {
    NSInteger colIdx = -1, row = -1;
    if (![self windowWithID:windowID outCol:&colIdx outRow:&row]) return NO;

    if (direction == PDDirectionLeft || direction == PDDirectionRight) {
        NSInteger target = colIdx + (direction == PDDirectionRight ? 1 : -1);
        if (target < 0 || target >= (NSInteger)_columns.count) return NO;
        [_columns exchangeObjectAtIndex:colIdx withObjectAtIndex:target];
        [self recomputeStripGeometryWithConfig:config snapDisplayX:NO];
    } else {
        PDStripColumn *column = _columns[colIdx];
        NSInteger target = row + (direction == PDDirectionDown ? 1 : -1);
        if (target < 0 || target >= (NSInteger)column.windows.count) return NO;
        [column ensureRowWeightsMatchWindowCount];
        [column.windows exchangeObjectAtIndex:row withObjectAtIndex:target];
        [column.rowWeights exchangeObjectAtIndex:row withObjectAtIndex:target];
        if (column.isStacked) {
            column.activeRow = target;
            column.needsStackRaise = YES;
        }
        column.needsResize = YES;
        _needsPositionCommit = YES;
    }
    return YES;
}

- (double)centeredViewportForCanvasWidth:(double)canvasW config:(PDConfig *)config {
    double totalW = [self totalStripWidthWithConfig:config];
    return round(-(canvasW - totalW) * 0.5);
}

- (double)clampViewportX:(double)vx canvasWidth:(double)canvasW {
    double minVx = fmin(0.0, _columns.firstObject.width - canvasW);
    double maxVx = _columns.lastObject.stripX;
    return fmax(minVx, fmin(maxVx, vx));
}

- (double)computeTargetViewportForColumnIndex:(NSInteger)colIdx
                                       mode:(PDFramingMode)mode
                                    display:(PDDisplayInfo *)display
                                     config:(PDConfig *)config {
    if (colIdx < 0 || colIdx >= (NSInteger)_columns.count) return _targetViewportX;
    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    double canvasW = canvas.size.width;
    double totalW = [self totalStripWidthWithConfig:config];
    PDStripColumn *col = _columns[colIdx];
    double colLeft = col.stripX;
    double colRight = col.stripX + col.width;
    double curTarget = _targetViewportX;

    if (mode == PDFramingModeCenter) {
        return round(colLeft + (col.width - canvasW) * 0.5);
    }
    if (mode == PDFramingModeAnchorLeft) {
        return round(colLeft);
    }
    if (mode == PDFramingModeAnchorRight) {
        return round(colRight - canvasW);
    }

    PDFocusMode fm = _focusMode;

    if (fm == PDFocusModeCenter) {
        return round(colLeft + (col.width - canvasW) * 0.5);
    }

    if (fm == PDFocusModeEdge) {
        if (_columns.count == 1) {
            return round(colLeft + (col.width - canvasW) * 0.5);
        }
        double curScreenLeft = colLeft - curTarget;
        double distLeft = fabs(curScreenLeft);
        double distRight = fabs((curScreenLeft + col.width) - canvasW);
        double desired;
        if (colIdx == 0 || (distLeft < distRight && colIdx != (NSInteger)_columns.count - 1)) {
            desired = colLeft;
        } else {
            desired = colRight - canvasW;
        }
        return round([self clampViewportX:desired canvasWidth:canvasW]);
    }

    if (totalW < canvasW && config.autoCenterNarrowStrip) {
        return [self centeredViewportForCanvasWidth:canvasW config:config];
    }

    if (mode == PDFramingModePreservePosition) {
        double canvasX = fmax(0.0, fmin(canvasW - col.width, col.displayStripX - _viewportX));
        return round(colLeft - canvasX);
    }

    double desired = curTarget;
    if (col.width > canvasW * 0.90) {

        desired = round(colLeft + (col.width - canvasW) * 0.5);
        if (col.width >= canvasW) return desired;
    } else if (colLeft < curTarget) {

        desired = colLeft;
    } else if (colRight > curTarget + canvasW) {

        desired = colRight - canvasW;
    } else {

        desired = curTarget;
    }

    return round([self clampViewportX:desired canvasWidth:canvasW]);
}

- (void)setTargetViewportX:(double)newTarget now:(double)now config:(PDConfig *)config animated:(BOOL)animated {
    _momentumCoasting = NO;
    BOOL shouldAnimate = animated && config.animationsEnabled && !config.reducedMotion;

    if (!shouldAnimate || fabs(newTarget - _viewportX) < kPositionEpsilon) {
        if (_viewportX != newTarget) _needsPositionCommit = YES;
        _viewportX = newTarget;
        _targetViewportX = newTarget;
        _viewportVelocity = 0.0;
        _easeDuration = 0.0;
        return;
    }

    if (newTarget == _targetViewportX && _easeDuration > 0.0) return;

    BOOL retargetingCubic = config.animationStyle == PDAnimationStyleEaseOutCubic &&
                           _easeDuration > 0.0 && (_viewportVelocity != 0.0 || _viewportX != _easeStartViewportX);
    _targetViewportX = newTarget;
    _easeStartViewportX = _viewportX;
    _easeStartTime = now;
    double speed = fmax(0.25, fmin(4.0, config.animationSpeed));
    _easeDuration = fmax(0.05, fmin(1.5, config.animationDuration / speed));
    _easeStartViewportSlope = 3.0;
    if (retargetingCubic) {

        double slope = _viewportVelocity * _easeDuration / (newTarget - _viewportX);
        _easeStartViewportSlope = fmax(0.0, fmin(3.0, slope));
    }
}

- (void)scrollToWindowID:(CGWindowID)wid
                    mode:(PDFramingMode)mode
                 display:(PDDisplayInfo *)display
                  config:(PDConfig *)config
                     now:(double)now
                animated:(BOOL)animated {
    NSInteger colIdx = -1, rowIdx = -1;
    PDManagedWindow *win = [self windowWithID:wid outCol:&colIdx outRow:&rowIdx];
    if (!win) return;

    _focusedWindowID = wid;
    PDStripColumn *col = _columns[colIdx];
    if (col.isStacked && col.activeRow != rowIdx) {
        col.activeRow = rowIdx;
        col.needsStackRaise = YES;
    }

    double newTarget = [self computeTargetViewportForColumnIndex:colIdx mode:mode display:display config:config];
    [self setTargetViewportX:newTarget now:now config:config animated:animated];

    if (mode == PDFramingModePreservePosition && animated && config.animationsEnabled &&
        !config.reducedMotion && config.animationStyle != PDAnimationStyleSpring) {
        double speed = fmax(0.25, fmin(4.0, config.animationSpeed));
        double duration = fmax(0.05, fmin(1.5, config.animationDuration / speed));

        for (PDStripColumn *movingCol in _columns) {
            if (movingCol.easeDuration > 0.0 ||
                fabs(movingCol.stripX - movingCol.displayStripX) <= kPositionEpsilon) continue;
            movingCol.easeStartStripX = movingCol.displayStripX;
            movingCol.easeStartTime = now;
            movingCol.easeDuration = duration;
        }
    }

    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    win.lastVisibleScreenX = canvas.origin.x + (col.stripX - newTarget);
    win.hasLastVisibleScreenX = YES;
}

- (void)reconcileViewportAfterLayoutWithDisplay:(PDDisplayInfo *)display
                                         config:(PDConfig *)config
                                            now:(double)now
                                       animated:(BOOL)animated {
    if (_columns.count == 0) return;
    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    double totalW = [self totalStripWidthWithConfig:config];

    if (_focusMode == PDFocusModeCenter && _focusedWindowID != kCGNullWindowID) {
        [self scrollToWindowID:_focusedWindowID mode:PDFramingModeEnsureVisible display:display config:config now:now animated:animated];
        return;
    }

    if (totalW < canvas.size.width && config.autoCenterNarrowStrip) {
        double centered = [self centeredViewportForCanvasWidth:canvas.size.width config:config];
        [self setTargetViewportX:centered now:now config:config animated:animated];
    } else if (totalW >= canvas.size.width) {
        double clamped = [self clampViewportX:_targetViewportX canvasWidth:canvas.size.width];
        if (fabs(clamped - _targetViewportX) > kPositionEpsilon) {
            [self setTargetViewportX:clamped now:now config:config animated:animated];
        }
    }
}

- (void)setFocusMode:(PDFocusMode)mode
             display:(PDDisplayInfo *)display
              config:(PDConfig *)config
                 now:(double)now
            animated:(BOOL)animated {
    PDFocusMode prevMode = _focusMode;
    _focusMode = mode;
    _hasCustomFocusMode = YES;

    if (_columns.count == 0 || !display) return;
    NSInteger colIdx = -1;
    if (_focusedWindowID != kCGNullWindowID) {
        [self windowWithID:_focusedWindowID outCol:&colIdx outRow:nil];
    }
    if (colIdx < 0) colIdx = 0;

    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    PDStripColumn *col = _columns[colIdx];

    if (mode == PDFocusModeCenter) {

        double winMid = (col.stripX - _targetViewportX) + col.width * 0.5;
        _unfocusEdgeHint = (winMid <= canvas.size.width * 0.5) ? -1.0 : 1.0;
        double centered = round(col.stripX + (col.width - canvas.size.width) * 0.5);
        [self setTargetViewportX:centered now:now config:config animated:animated];
    } else if (mode == PDFocusModeDefault && prevMode == PDFocusModeCenter && _unfocusEdgeHint != 0.0) {

        double totalW = [self totalStripWidthWithConfig:config];
        double restored;
        if (totalW < canvas.size.width && config.autoCenterNarrowStrip) {
            restored = [self centeredViewportForCanvasWidth:canvas.size.width config:config];
        } else if (colIdx == 0) {
            restored = col.stripX;
        } else if (colIdx == (NSInteger)_columns.count - 1) {
            restored = col.stripX + col.width - canvas.size.width;
        } else {
            restored = (_unfocusEdgeHint < 0.0) ? col.stripX : (col.stripX + col.width - canvas.size.width);
        }
        _unfocusEdgeHint = 0.0;
        restored = round([self clampViewportX:restored canvasWidth:canvas.size.width]);
        [self setTargetViewportX:restored now:now config:config animated:animated];
    } else {
        double target = [self computeTargetViewportForColumnIndex:colIdx mode:PDFramingModeEnsureVisible display:display config:config];
        [self setTargetViewportX:target now:now config:config animated:animated];
    }
}

- (nullable PDManagedWindow *)findTargetWindowForViewportX:(double)projViewportX
                                               movingRight:(BOOL)movingRight
                                                   display:(PDDisplayInfo *)display
                                                    config:(PDConfig *)config {
    if (_columns.count == 0) return nil;
    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    double viewLeft = projViewportX;
    double viewRight = projViewportX + canvas.size.width;

    if (_focusedWindowID != kCGNullWindowID) {
        NSInteger curColIdx = -1, curRowIdx = -1;
        PDManagedWindow *curWin = [self windowWithID:_focusedWindowID outCol:&curColIdx outRow:&curRowIdx];
        if (curWin && curColIdx >= 0) {
            PDStripColumn *curCol = _columns[curColIdx];
            if (curCol.stripX >= viewLeft - 1.0 && curCol.stripX + curCol.width <= viewRight + 1.0) {
                return curWin;
            }
        }
    }

    NSMutableArray<PDStripColumn *> *intersecting = [NSMutableArray array];
    for (PDStripColumn *col in _columns) {
        if (col.stripX + col.width > viewLeft && col.stripX < viewRight) {
            [intersecting addObject:col];
        }
    }

    if (intersecting.count == 0) {
        PDStripColumn *edgeCol = movingRight ? _columns.lastObject : _columns.firstObject;
        return [self mostRecentlyFocusedWindowInColumn:edgeCol];
    }

    NSArray<PDStripColumn *> *ordered = movingRight ? intersecting : [[intersecting reverseObjectEnumerator] allObjects];

    for (PDStripColumn *col in ordered) {
        if (col.stripX >= viewLeft - 1.0 && col.stripX + col.width <= viewRight + 1.0) {
            return [self mostRecentlyFocusedWindowInColumn:col];
        }
    }

    if (ordered.count == 1) {
        return [self mostRecentlyFocusedWindowInColumn:ordered[0]];
    }

    PDStripColumn *bestCol = ordered[0];
    double bestRatio = -1.0;
    for (PDStripColumn *col in ordered) {
        double visL = fmax(col.stripX, viewLeft);
        double visR = fmin(col.stripX + col.width, viewRight);
        double ratio = (col.width > 1.0) ? (fmax(0.0, visR - visL) / col.width) : 0.0;
        if (ratio > bestRatio) {
            bestRatio = ratio;
            bestCol = col;
        }
    }
    return [self mostRecentlyFocusedWindowInColumn:bestCol];
}

- (void)beginInteractiveScroll {
    _interactiveActive = YES;
    _momentumCoasting = NO;
    _viewportVelocity = 0.0;
    _easeDuration = 0.0;
    _targetViewportX = _viewportX;
    _interactiveStartViewportX = _viewportX;
}

- (void)applyInteractiveDeltaX:(double)dx display:(PDDisplayInfo *)display config:(PDConfig *)config {

    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    double nextVx = [self clampViewportX:_viewportX - dx canvasWidth:canvas.size.width];

    _viewportX = nextVx;
    _targetViewportX = nextVx;

    if (_columns.count > 0) {
        BOOL movingRight = (_viewportX > _interactiveStartViewportX);
        PDManagedWindow *preview = [self findTargetWindowForViewportX:_viewportX
                                                          movingRight:movingRight
                                                              display:display
                                                               config:config];
        if (preview) {
            _focusedWindowID = preview.windowID;
        }
    }
}

- (nullable PDManagedWindow *)endInteractiveScrollWithVelocity:(double)vx
                                                      display:(PDDisplayInfo *)display
                                                       config:(PDConfig *)config
                                                          now:(double)now {
    _interactiveActive = NO;
    if (_columns.count == 0) return nil;

    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    double canvasW = canvas.size.width;

    double viewportVel = -vx;

    double projectedViewportX = _viewportX;
    if (config.gestureMomentum && fabs(viewportVel) > 80.0) {

        const double friction = 6.5;
        projectedViewportX = _viewportX + (viewportVel / friction);
        _viewportVelocity = viewportVel;
    } else {
        _viewportVelocity = 0.0;
    }

    BOOL movingRight = (projectedViewportX >= _interactiveStartViewportX);
    if (fabs(viewportVel) > 60.0) {
        movingRight = (viewportVel > 0.0);
    }

    projectedViewportX = [self clampViewportX:projectedViewportX canvasWidth:canvasW];
    PDManagedWindow *chosen = [self findTargetWindowForViewportX:projectedViewportX
                                                     movingRight:movingRight
                                                         display:display
                                                          config:config];

    if (!chosen) {
        chosen = [self bestVisibleWindowForDisplay:display config:config];
    }
    if (!chosen) return nil;

    _targetViewportX = projectedViewportX;
    NSInteger colIdx = -1;
    [self windowWithID:chosen.windowID outCol:&colIdx outRow:nil];
    double snappedTarget = round(projectedViewportX);
    if (colIdx >= 0) {
        PDStripColumn *col = _columns[colIdx];
        BOOL fullyVisible = col.stripX >= projectedViewportX - 0.5 &&
                            col.stripX + col.width <= projectedViewportX + canvasW + 0.5;
        if (_focusMode != PDFocusModeDefault || !fullyVisible) {
            snappedTarget = [self computeTargetViewportForColumnIndex:colIdx mode:PDFramingModeEnsureVisible
                                                             display:display config:config];
        }
    }

    [self setTargetViewportX:snappedTarget now:now config:config animated:YES];
    _focusedWindowID = chosen.windowID;
    return chosen;
}

static double easeOutCubic(double t) {
    double inv = 1.0 - t;
    return 1.0 - inv * inv * inv;
}

static double easeOutExpo(double t) {
    return (t >= 1.0) ? 1.0 : (1.0 - pow(2.0, -10.0 * t));
}

static double easeInOutSine(double t) {
    return 0.5 * (1.0 - cos(M_PI * t));
}

static double easeOutBack(double t) {

    const double c1 = 1.35;
    const double c3 = c1 + 1.0;
    double tm1 = t - 1.0;
    return 1.0 + c3 * tm1 * tm1 * tm1 + c1 * tm1 * tm1;
}

static double evaluateEaseCurve(PDAnimationStyle style, double t) {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    switch (style) {
        case PDAnimationStyleEaseOutExpo:  return easeOutExpo(t);
        case PDAnimationStyleEaseInOut:    return easeInOutSine(t);
        case PDAnimationStyleEaseOutBack:  return easeOutBack(t);
        case PDAnimationStyleLinear:       return t;
        case PDAnimationStyleEaseOutCubic:
        case PDAnimationStyleSpring:
        default:                           return easeOutCubic(t);
    }
}

- (BOOL)stepAnimationWithDT:(double)dt now:(double)now display:(PDDisplayInfo *)display config:(PDConfig *)config {
    (void)display;
    if (dt <= 0.0) dt = 1.0 / 60.0;
    if (dt > 0.025) dt = 0.025;

    BOOL stillMoving = NO;
    BOOL instant = !config.animationsEnabled || config.reducedMotion;
    double speed = fmax(0.25, fmin(4.0, config.animationSpeed));
    double curveDuration = fmax(0.05, fmin(1.5, config.animationDuration / speed));

    if (!_interactiveActive) {
        double dist = _targetViewportX - _viewportX;
        if (instant) {
            _viewportX = _targetViewportX;
            _viewportVelocity = 0.0;
            _easeDuration = 0.0;
        } else if (config.animationStyle == PDAnimationStyleSpring) {
            _easeDuration = 0.0;
            if (fabs(dist) > kPositionEpsilon || fabs(_viewportVelocity) > kVelocityEpsilon) {

                double k = fmax(60.0, config.springStiffness) * speed * speed;
                double c = fmax(6.0, config.springDamping) * speed;
                int substeps = (int)ceil(dt / 0.004);
                if (substeps < 1) substeps = 1;
                if (substeps > 16) substeps = 16;
                double h = dt / (double)substeps;
                for (int s = 0; s < substeps; s++) {
                    double accel = k * (_targetViewportX - _viewportX) - c * _viewportVelocity;
                    _viewportVelocity += accel * h;
                    _viewportX += _viewportVelocity * h;
                }
                if (fabs(_targetViewportX - _viewportX) <= kPositionEpsilon && fabs(_viewportVelocity) <= kVelocityEpsilon) {
                    _viewportX = _targetViewportX;
                    _viewportVelocity = 0.0;
                } else {
                    stillMoving = YES;
                }
            } else {
                _viewportX = _targetViewportX;
                _viewportVelocity = 0.0;
            }
        } else {

            if (_easeDuration <= 0.0 && fabs(dist) > kPositionEpsilon) {

                _easeStartViewportX = _viewportX;
                _easeStartTime = now;
                _easeDuration = curveDuration;
                _easeStartViewportSlope = 3.0;
            }
            if (_easeDuration > 0.0) {
                double t = (now - _easeStartTime) / _easeDuration;
                if (t >= 1.0) {
                    _viewportX = _targetViewportX;
                    _viewportVelocity = 0.0;
                    _easeDuration = 0.0;
                } else {
                    if (t < 0.0) t = 0.0;
                    double eased = evaluateEaseCurve(config.animationStyle, t);
                    double distance = _targetViewportX - _easeStartViewportX;
                    double prev = _viewportX;
                    if (config.animationStyle == PDAnimationStyleEaseOutCubic) {

                        double remaining = 1.0 - t;
                        double correction = _easeStartViewportSlope - 3.0;
                        eased += correction * t * remaining * remaining;
                        double slope = 3.0 * remaining * remaining + correction * remaining * (1.0 - 3.0 * t);
                        _viewportVelocity = slope * distance / _easeDuration;
                    }
                    _viewportX = _easeStartViewportX + distance * eased;
                    if (config.animationStyle != PDAnimationStyleEaseOutCubic) {
                        _viewportVelocity = (_viewportX - prev) / dt;
                    }
                    stillMoving = YES;
                }
            } else {
                _viewportX = _targetViewportX;
                _viewportVelocity = 0.0;
            }
        }
    } else {

        stillMoving = YES;
    }

    if (config.animationStyle == PDAnimationStyleSpring) {
        double colK = fmax(120.0, config.springStiffness) * speed * speed;
        double colC = fmax(10.0, config.springDamping) * speed;
        int colSubsteps = (int)ceil(dt / 0.004);
        if (colSubsteps < 1) colSubsteps = 1;
        if (colSubsteps > 16) colSubsteps = 16;
        double colH = dt / (double)colSubsteps;

        for (PDStripColumn *col in _columns) {
            col.easeDuration = 0.0;
            double cd = col.stripX - col.displayStripX;
            if (instant || (fabs(cd) <= kPositionEpsilon && fabs(col.stripVelocityX) <= kVelocityEpsilon)) {
                col.displayStripX = col.stripX;
                col.stripVelocityX = 0.0;
            } else {
                for (int s = 0; s < colSubsteps; s++) {
                    double accel = colK * (col.stripX - col.displayStripX) - colC * col.stripVelocityX;
                    col.stripVelocityX += accel * colH;
                    col.displayStripX += col.stripVelocityX * colH;
                }
                if (fabs(col.stripX - col.displayStripX) <= kPositionEpsilon && fabs(col.stripVelocityX) <= kVelocityEpsilon) {
                    col.displayStripX = col.stripX;
                    col.stripVelocityX = 0.0;
                } else {
                    stillMoving = YES;
                }
            }
        }
    } else {
        for (PDStripColumn *col in _columns) {
            double cd = col.stripX - col.displayStripX;
            if (instant) {
                col.displayStripX = col.stripX;
                col.stripVelocityX = 0.0;
                col.easeDuration = 0.0;
                continue;
            }
            if (col.easeDuration <= 0.0 && fabs(cd) > kPositionEpsilon) {
                col.easeStartStripX = col.displayStripX;
                col.easeStartTime = now;
                col.easeDuration = curveDuration;
            }
            if (col.easeDuration > 0.0) {
                double t = (now - col.easeStartTime) / col.easeDuration;
                if (t >= 1.0) {
                    col.displayStripX = col.stripX;
                    col.stripVelocityX = 0.0;
                    col.easeDuration = 0.0;
                } else {
                    if (t < 0.0) t = 0.0;
                    double eased = evaluateEaseCurve(config.animationStyle, t);
                    col.displayStripX = col.easeStartStripX + (col.stripX - col.easeStartStripX) * eased;
                    stillMoving = YES;
                }
            } else {
                col.displayStripX = col.stripX;
                col.stripVelocityX = 0.0;
            }
        }
    }

    return stillMoving;
}

static double clampScreenX(double logicalX, double width, double actualWidth, PDDisplayInfo *display, PDConfig *config) {
    double dispLeft = display.cgFrame.origin.x;
    double dispRight = CGRectGetMaxX(display.cgFrame);
    double edgeMargin = fmax(1.0, config.edgeSpacing);

    double leftPeek  = (config.outerGapLeft >= 3.0)  ? fmin(edgeMargin, config.outerGapLeft - 2.0)  : edgeMargin;
    double rightPeek = (config.outerGapRight >= 3.0) ? fmin(edgeMargin, config.outerGapRight - 2.0) : edgeMargin;

    double effectiveW = fmax(width, actualWidth);
    double minX = display.hasLeftNeighbor ? dispLeft : (dispLeft + leftPeek - effectiveW);
    double maxX = display.hasRightNeighbor ? (dispRight - effectiveW) : (dispRight - rightPeek);
    if (minX > maxX) {
        return dispLeft;
    }
    return fmax(minX, fmin(logicalX, maxX));
}

- (CGRect)computeFrameForColumn:(PDStripColumn *)col
                            row:(NSInteger)row
                         splitY:(double * _Nullable)splitY
                         canvas:(CGRect)canvas
                        display:(PDDisplayInfo *)display
                         config:(PDConfig *)config {
    PDManagedWindow *win = (row >= 0 && row < (NSInteger)col.windows.count) ? col.windows[row] : nil;
    double actualW = (win && win.hasAppliedFrame) ? win.lastAppliedFrame.size.width : col.width;

    double logicalX = round(canvas.origin.x + col.displayStripX) - round(_viewportX);
    double clampedX = clampScreenX(logicalX, col.width, actualW, display, config);
    double w = col.width;
    NSInteger n = (NSInteger)col.windows.count;

    if (n <= 1) {
        return CGRectMake(round(clampedX), round(canvas.origin.y), round(w), round(canvas.size.height));
    }

    if (col.isStacked) {
        NSInteger activeRow = MAX(0, MIN(col.activeRow, n - 1));
        double h = fmax(kStackMinHeight, canvas.size.height - ((double)(n - 1) * kAccordionPeek));
        double y;
        if (row <= activeRow) {
            y = canvas.origin.y + (double)row * kAccordionPeek;
        } else {
            y = canvas.origin.y + (double)activeRow * kAccordionPeek + h + (double)(row - activeRow - 1) * kAccordionPeek;
        }
        return CGRectMake(round(clampedX), round(y), round(w), round(h));
    } else {

        if (col.rowWeights.count != (NSUInteger)n) [col resetEqualRowWeights];
        double gap = fmax(0.0, config.innerGap);
        double available = fmax(80.0 * (double)n, canvas.size.height - gap * (double)(n - 1));
        double y = splitY ? *splitY : canvas.origin.y;
        if (!splitY) {
            for (NSInteger i = 0; i < row; i++) {
                y += floor(fmax(80.0, available * col.rowWeights[i].doubleValue)) + gap;
            }
        }
        double h = (row == n - 1)
            ? fmax(80.0, CGRectGetMaxY(canvas) - y)
            : floor(fmax(80.0, available * col.rowWeights[row].doubleValue));
        if (splitY) *splitY = y + (h + gap);
        return CGRectMake(round(clampedX), round(y), round(w), round(h));
    }
}

- (BOOL)hasActiveMotion {
    if (_needsPositionCommit || _interactiveActive || _easeDuration > 0.0) return YES;
    if (fabs(_targetViewportX - _viewportX) > kPositionEpsilon || fabs(_viewportVelocity) > kVelocityEpsilon) {
        return YES;
    }
    for (PDStripColumn *col in _columns) {
        if (col.easeDuration > 0.0 ||
            fabs(col.stripX - col.displayStripX) > kPositionEpsilon ||
            fabs(col.stripVelocityX) > kVelocityEpsilon) {
            return YES;
        }
        if (col.needsResize || (col.isStacked && col.needsStackRaise && col.windows.count > 1)) {
            return YES;
        }
    }
    return NO;
}

- (void)commitLayoutToWorker:(PDAXWorker *)worker
                     display:(PDDisplayInfo *)display
                      config:(PDConfig *)config
                 forceResize:(BOOL)forceResize {
    _needsPositionCommit = NO;
    if (_columns.count == 0) return;
    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];

    NSInteger total = forceResize ? 0 : [self totalWindowCount];
    PDManagedWindow * __unsafe_unretained stackWins[64];
    CGPoint stackCoords[64];
    PDManagedWindow * __unsafe_unretained *posWins = total <= 64
        ? stackWins
        : (PDManagedWindow * __unsafe_unretained *)malloc(sizeof(PDManagedWindow *) * (size_t)total);
    CGPoint *posCoords = total <= 64 ? stackCoords : malloc(sizeof(CGPoint) * (size_t)total);
    NSUInteger posCount = 0;
    uint64_t preSkipped = 0;

    for (PDStripColumn *col in _columns) {
        NSInteger n = (NSInteger)col.windows.count;
        double splitY = canvas.origin.y;
        BOOL resizeColumn = forceResize || col.needsResize;
        col.needsResize = NO;
        for (NSInteger r = 0; r < n; r++) {
            PDManagedWindow *win = col.windows[r];
            CGRect target = [self computeFrameForColumn:col row:r splitY:&splitY
                                                 canvas:canvas display:display config:config];
            if (resizeColumn || !win.hasAppliedFrame) {
                [worker enqueueFrame:target forWindow:win];
            } else if (fabs(win.lastAppliedFrame.origin.x - target.origin.x) < 0.5 &&
                       fabs(win.lastAppliedFrame.origin.y - target.origin.y) < 0.5) {
                preSkipped++;
            } else {
                posWins[posCount] = win;
                posCoords[posCount] = target.origin;
                posCount++;
            }
        }
        if (col.isStacked && col.needsStackRaise && n > 1) {
            col.needsStackRaise = NO;
            NSInteger ar = MAX(0, MIN(col.activeRow, n - 1));
            for (NSInteger r = 0; r < n; r++) {
                if (r != ar) [worker raiseWindowAsync:col.windows[r]];
            }
            [worker raiseWindowAsync:col.windows[ar]];
        }
    }

    if (preSkipped > 0) [worker recordSkippedRedundantWrites:preSkipped];
    if (posCount > 0) [worker commitSynchronizedPositions:posWins positions:posCoords count:posCount];
    if (posWins != stackWins) free(posWins);
    if (posCoords != stackCoords) free(posCoords);
}

- (BOOL)currentScreenFrameForWindowID:(CGWindowID)wid
                              display:(PDDisplayInfo *)display
                               config:(PDConfig *)config
                             outFrame:(CGRect *)outFrame {
    NSInteger colIdx = -1, rowIdx = -1;
    if (![self windowWithID:wid outCol:&colIdx outRow:&rowIdx]) return NO;
    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    CGRect frame = [self computeFrameForColumn:_columns[colIdx] row:rowIdx splitY:NULL canvas:canvas display:display config:config];
    if (outFrame) *outFrame = frame;
    return YES;
}

- (nullable PDManagedWindow *)windowAtCGPoint:(CGPoint)pt display:(PDDisplayInfo *)display config:(PDConfig *)config {
    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];

    PDManagedWindow *fallback = nil;
    for (PDStripColumn *col in _columns) {
        double logicalX = canvas.origin.x + (col.displayStripX - _viewportX);
        BOOL isOnScreen = (logicalX + col.width > canvas.origin.x + 2.0) && (logicalX < CGRectGetMaxX(canvas) - 2.0);
        double splitY = canvas.origin.y;
        for (NSInteger r = 0; r < (NSInteger)col.windows.count; r++) {
            PDManagedWindow *win = col.windows[r];
            CGRect f = [self computeFrameForColumn:col row:r splitY:&splitY canvas:canvas display:display config:config];
            if (CGRectContainsPoint(f, pt)) {
                if (isOnScreen) return win;
                fallback = win;
            }
        }
    }
    return fallback;
}

- (nullable PDManagedWindow *)bestVisibleWindowForDisplay:(PDDisplayInfo *)display config:(PDConfig *)config {
    if (_columns.count == 0) return nil;
    CGRect canvas = [PDStripSpace canvasForDisplay:display config:config];
    double viewLeft = _viewportX;
    double viewRight = _viewportX + canvas.size.width;
    PDStripColumn *best = _columns[0];
    double bestOverlap = -1.0;

    for (PDStripColumn *col in _columns) {
        double l = fmax(col.stripX, viewLeft);
        double r = fmin(col.stripX + col.width, viewRight);
        double overlap = r - l;
        if (overlap > bestOverlap) {
            bestOverlap = overlap;
            best = col;
        }
    }
    return [self mostRecentlyFocusedWindowInColumn:best];
}

@end
