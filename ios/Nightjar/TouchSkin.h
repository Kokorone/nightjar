#pragma once
#import "Bridge.h"
#import <UIKit/UIKit.h>
// Core Graphics translation of PadSkin70 / PadPainter / PadPainterControls.
void nj_draw_touch_control(CGContextRef, NSUInteger control, CGRect box,
                           NjTouchVisual state, uint32_t glyph, BOOL swapped,
                           CGFloat deadzone);
