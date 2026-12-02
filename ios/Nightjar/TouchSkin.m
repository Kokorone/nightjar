#import "TouchSkin.h"
#include <math.h>

// app/src/main/res/values/design_tokens.xml: nj_pad_skin_* (ARGB).
static const uint32_t fill = 0x990B0D12, rim = 0xB8E6EAF2, label = 0xEBF5F7FA,
                      pressedFill = 0x8CCE1E49, pressedRim = 0xFFFF7596,
                      inkShadow = 0x73000000;
static uint32_t fade(uint32_t c, CGFloat a) {
  return (c & 0xFFFFFF) |
         ((uint32_t)MIN(255, MAX(0, round((c >> 24) * a))) << 24);
}
static uint32_t blend(uint32_t a, uint32_t b, CGFloat t) {
  uint32_t c = 0;
  t = MIN(1, MAX(0, t));
  for (int s = 0; s <= 24; s += 8)
    c |= ((uint32_t)round(((a >> s) & 255) * (1 - t) + ((b >> s) & 255) * t))
         << s;
  return c;
}
static void color(CGContextRef c, uint32_t v, BOOL stroke) {
  CGFloat r = ((v >> 16) & 255) / 255.0, g = ((v >> 8) & 255) / 255.0,
          b = (v & 255) / 255.0, a = (v >> 24) / 255.0;
  if (stroke)
    CGContextSetRGBStrokeColor(c, r, g, b, a);
  else
    CGContextSetRGBFillColor(c, r, g, b, a);
}
static void ellipse(CGContextRef c, CGRect r, uint32_t v, CGFloat weight) {
  color(c, v, weight > 0);
  if (weight > 0) {
    CGContextSetLineWidth(c, weight);
    CGContextStrokeEllipseInRect(c, r);
  } else
    CGContextFillEllipseInRect(c, r);
}
static void circle(CGContextRef c, CGFloat x, CGFloat y, CGFloat r, uint32_t v,
                   CGFloat weight) {
  ellipse(c, CGRectMake(x - r, y - r, r * 2, r * 2), v, weight);
}
static void rounded(CGContextRef c, CGRect r, CGFloat radius, uint32_t v,
                    CGFloat weight) {
  CGPathRef p = CGPathCreateWithRoundedRect(r, radius, radius, NULL);
  CGContextAddPath(c, p);
  color(c, v, weight > 0);
  if (weight > 0) {
    CGContextSetLineWidth(c, weight);
    CGContextStrokePath(c);
  } else
    CGContextFillPath(c);
  CGPathRelease(p);
}
static void line(CGContextRef c, CGPoint a, CGPoint b, uint32_t v,
                 CGFloat weight) {
  color(c, v, YES);
  CGContextSetLineWidth(c, weight);
  CGContextMoveToPoint(c, a.x, a.y);
  CGContextAddLineToPoint(c, b.x, b.y);
  CGContextStrokePath(c);
}
static void arc(CGContextRef c, CGFloat x, CGFloat y, CGFloat rx, CGFloat ry,
                CGFloat start, CGFloat sweep, uint32_t v, CGFloat weight) {
  CGMutablePathRef p = CGPathCreateMutable();
  CGAffineTransform t = CGAffineTransformMake(rx, 0, 0, ry, x, y);
  CGPathAddRelativeArc(p, &t, 0, 0, 1, start * M_PI / 180, sweep * M_PI / 180);
  CGContextAddPath(c, p);
  color(c, v, YES);
  CGContextSetLineWidth(c, weight);
  CGContextStrokePath(c);
  CGPathRelease(p);
}
static void text(NSString *s, CGPoint center, CGFloat size) {
  UIFont *font = [UIFont fontWithName:@"FigtreeLight-SemiBold" size:size]
                     ?: [UIFont systemFontOfSize:size
                                          weight:UIFontWeightSemibold];
  UIColor *ink = [UIColor colorWithRed:245 / 255.0
                                 green:247 / 255.0
                                  blue:250 / 255.0
                                 alpha:235 / 255.0];
  NSDictionary *attrs =
      @{NSFontAttributeName : font, NSForegroundColorAttributeName : ink};
  CGSize box = [s sizeWithAttributes:attrs];
  CGPoint at = CGPointMake(center.x - box.width / 2, center.y - box.height / 2);
  [s drawAtPoint:at
      withAttributes:@{
        NSFontAttributeName : font,
        NSStrokeColorAttributeName :
            [UIColor colorWithWhite:0 alpha:MIN(1, 115 / 255.0 * 1.75)],
        NSStrokeWidthAttributeName : @(200 / MAX(1, size)),
        NSForegroundColorAttributeName : ink
      }];
  [s drawAtPoint:at withAttributes:attrs];
}
static void glow(CGContextRef c, CGPoint p, CGFloat rx, CGFloat ry,
                 CGFloat level) {
  if (level <= 0)
    return;
  CGFloat shares[] = {.36, .22, .11, .05};
  for (int i = 0; i < 4; i++) {
    CGFloat out = (i + .5) * 13 / 4.0;
    ellipse(c,
            CGRectMake(p.x - rx - out, p.y - ry - out, (rx + out) * 2,
                       (ry + out) * 2),
            fade(pressedRim, level * shares[i]), 13 / 4.0);
  }
}
// Same solid fills, dark keylines, machined grooves and catchlights as
// PadSkin70.
static void disc(CGContextRef c, CGPoint p, CGFloat rx, CGFloat ry,
                 uint32_t body, uint32_t edge, CGFloat sunk) {
  rx -= sunk + .75;
  ry -= sunk + .75;
  if (rx <= 0 || ry <= 0)
    return;
  CGRect r = CGRectMake(p.x - rx, p.y - ry, rx * 2, ry * 2);
  ellipse(c, r, inkShadow, 3.5);
  ellipse(c, r, body, 0);
  CGFloat groove = 1.5 * 1.45;
  if (rx > groove + 2 && ry > groove + 2) {
    ellipse(c, CGRectInset(r, groove, groove), 0x48000000, 1.25);
    arc(c, p.x, p.y, rx - 1.65, ry - 1.65, 205, 130, 0x36FFFFFF, 1.2);
    arc(c, p.x, p.y, rx - groove, ry - groove, 35, 110, 0x18FFFFFF, 1);
  }
  ellipse(c, r, edge, 1.5);
}
static void button_disc(CGContextRef c, CGPoint p, CGFloat rx, CGFloat ry,
                        CGFloat level) {
  glow(c, p, rx, ry, level);
  disc(c, p, rx, ry, blend(fill, pressedFill, level),
       blend(rim, pressedRim, level), 1.5 * level);
}
static void glow_slab(CGContextRef c, CGRect r, CGFloat radius, CGFloat level) {
  if (level <= 0)
    return;
  CGFloat shares[] = {.36, .22, .11, .05};
  for (int i = 0; i < 4; i++) {
    CGFloat out = (i + .5) * 13 / 4.0;
    rounded(c, CGRectInset(r, -out, -out), radius + out,
            fade(pressedRim, level * shares[i]), 13 / 4.0);
  }
}
static void slab(CGContextRef c, CGRect box, CGFloat radius, CGFloat level) {
  glow_slab(c, box, radius, level);
  CGFloat sink = level * 1.5;
  CGRect r = CGRectInset(box, sink + .75, sink + .75);
  CGFloat rad = MAX(0, radius - sink - .75);
  rounded(c, r, rad, inkShadow, 3.5);
  rounded(c, r, rad, blend(fill, pressedFill, level), 0);
  CGFloat inset = 1.5 * 1.35;
  rounded(c, CGRectInset(r, inset, inset), MAX(0, rad - inset), 0x48000000, 1);
  CGFloat x0 = CGRectGetMinX(r) + MAX(3, rad * .65),
          x1 = CGRectGetMaxX(r) - MAX(3, rad * .65);
  line(c, CGPointMake(x0, CGRectGetMinY(r) + 2),
       CGPointMake(x1, CGRectGetMinY(r) + 2), 0x36FFFFFF, 1.15);
  line(c, CGPointMake(x0, CGRectGetMaxY(r) - 2),
       CGPointMake(x1, CGRectGetMaxY(r) - 2), 0x18FFFFFF, 1);
  rounded(c, r, rad, blend(rim, pressedRim, level), 1.5);
}
static void glyph(CGContextRef c, uint32_t family, NSUInteger index, CGPoint p,
                  CGFloat r) {
  if (family != 1) {
    NSArray *names =
        family == 2 ? @[ @"B", @"A", @"Y", @"X" ] : @[ @"A", @"B", @"X", @"Y" ];
    text(names[index], p, r * .95);
    return;
  }
  CGFloat s = r * .42, weight = MAX(1.5, s * .24);
  for (int pass = 0; pass < 2; pass++) {
    uint32_t ink = pass ? label : fade(inkShadow, 1.75);
    CGFloat w = weight + (pass ? 0 : 2);
    switch (index) {
    case 0:
      line(c, CGPointMake(p.x - s * .8, p.y - s * .8),
           CGPointMake(p.x + s * .8, p.y + s * .8), ink, w);
      line(c, CGPointMake(p.x - s * .8, p.y + s * .8),
           CGPointMake(p.x + s * .8, p.y - s * .8), ink, w);
      break;
    case 1:
      circle(c, p.x, p.y, s * .9, ink, w);
      break;
    case 2:
      rounded(c, CGRectMake(p.x - s * .78, p.y - s * .78, s * 1.56, s * 1.56),
              s * .1, ink, w);
      break;
    default:
      color(c, ink, YES);
      CGContextSetLineWidth(c, w);
      CGContextMoveToPoint(c, p.x, p.y - s);
      CGContextAddLineToPoint(c, p.x + s * .98, p.y + s * .66);
      CGContextAddLineToPoint(c, p.x - s * .98, p.y + s * .66);
      CGContextClosePath(c);
      CGContextStrokePath(c);
      break;
    }
  }
}
static CGPathRef plus(CGRect b, CGFloat arm, CGFloat r) {
  CGFloat l = b.origin.x, t = b.origin.y, w = b.size.width, h = b.size.height,
          ax = (w - arm) / 2, bx = ax + arm, ay = (h - arm) / 2, by = ay + arm,
          right = l + w, bottom = t + h;
  CGMutablePathRef p = CGPathCreateMutable();
  CGPathMoveToPoint(p, NULL, l + ax + r, t);
  CGPathAddLineToPoint(p, NULL, l + bx - r, t);
  CGPathAddQuadCurveToPoint(p, NULL, l + bx, t, l + bx, t + r);
  CGPathAddLineToPoint(p, NULL, l + bx, t + ay);
  CGPathAddLineToPoint(p, NULL, right - r, t + ay);
  CGPathAddQuadCurveToPoint(p, NULL, right, t + ay, right, t + ay + r);
  CGPathAddLineToPoint(p, NULL, right, t + by - r);
  CGPathAddQuadCurveToPoint(p, NULL, right, t + by, right - r, t + by);
  CGPathAddLineToPoint(p, NULL, l + bx, t + by);
  CGPathAddLineToPoint(p, NULL, l + bx, bottom - r);
  CGPathAddQuadCurveToPoint(p, NULL, l + bx, bottom, l + bx - r, bottom);
  CGPathAddLineToPoint(p, NULL, l + ax + r, bottom);
  CGPathAddQuadCurveToPoint(p, NULL, l + ax, bottom, l + ax, bottom - r);
  CGPathAddLineToPoint(p, NULL, l + ax, t + by);
  CGPathAddLineToPoint(p, NULL, l + r, t + by);
  CGPathAddQuadCurveToPoint(p, NULL, l, t + by, l, t + by - r);
  CGPathAddLineToPoint(p, NULL, l, t + ay + r);
  CGPathAddQuadCurveToPoint(p, NULL, l, t + ay, l + r, t + ay);
  CGPathAddLineToPoint(p, NULL, l + ax, t + ay);
  CGPathAddLineToPoint(p, NULL, l + ax, t + r);
  CGPathAddQuadCurveToPoint(p, NULL, l + ax, t, l + ax + r, t);
  CGPathCloseSubpath(p);
  return p;
}
static void cross(CGContextRef c, CGRect b, NjTouchVisual v) {
  CGFloat size = MIN(b.size.width, b.size.height), arm = size * .34,
          r = size * .07;
  CGRect a = CGRectInset(b, 3.75, 3.75);
  CGPoint p = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
  // PadPainterHalo: each arm spills only beyond its own bar, outside the cross.
  CGFloat l = b.origin.x + 3, t = b.origin.y + 3, right = CGRectGetMaxX(b) - 3,
          bottom = CGRectGetMaxY(b) - 3;
  CGRect halos[] = {
      CGRectMake(p.x - arm / 2, t, arm, p.y - arm / 2 - t),
      CGRectMake(p.x - arm / 2, p.y + arm / 2, arm, bottom - p.y - arm / 2),
      CGRectMake(l, p.y - arm / 2, p.x - arm / 2 - l, arm),
      CGRectMake(p.x + arm / 2, p.y - arm / 2, right - p.x - arm / 2, arm)};
  CGRect clips[] = {
      CGRectMake(l - 13, t - 13, right - l + 26, p.y - arm / 2 - t + 13),
      CGRectMake(l - 13, p.y + arm / 2, right - l + 26,
                 bottom + 13 - p.y - arm / 2),
      CGRectMake(l - 13, t - 13, p.x - arm / 2 - l + 13, bottom - t + 26),
      CGRectMake(p.x + arm / 2, t - 13, right + 13 - p.x - arm / 2,
                 bottom - t + 26)};
  for (int i = 0; i < 4; i++) {
    CGContextSaveGState(c);
    CGContextClipToRect(c, clips[i]);
    glow_slab(c, halos[i], r, v.press[i]);
    CGContextRestoreGState(c);
  }
  CGPathRef path = plus(a, arm, r);
  color(c, inkShadow, YES);
  CGContextSetLineWidth(c, 3.5);
  CGContextAddPath(c, path);
  CGContextStrokePath(c);
  color(c, fill, NO);
  CGContextAddPath(c, path);
  CGContextFillPath(c);
  CGFloat rx = (a.size.width - arm) / 2, ry = (a.size.height - arm) / 2;
  CGRect arms[] = {
      CGRectMake(p.x - arm / 2, a.origin.y, arm, ry + r),
      CGRectMake(p.x - arm / 2, CGRectGetMaxY(a) - ry - r, arm, ry + r),
      CGRectMake(a.origin.x, p.y - arm / 2, rx + r, arm),
      CGRectMake(CGRectGetMaxX(a) - rx - r, p.y - arm / 2, rx + r, arm)};
  for (int i = 0; i < 4; i++)
    if (v.press[i] > 0)
      rounded(c, arms[i], r, fade(pressedFill, v.press[i]), 0);
  circle(c, p.x, p.y, arm * .27, 0x44000000, 0);
  circle(c, p.x, p.y, arm * .27, fade(rim, .45), 1.2);
  circle(c, p.x, p.y, MAX(1.5, arm * .07), fade(rim, .32), 0);
  color(c, rim, YES);
  CGContextSetLineWidth(c, 1.5);
  CGContextAddPath(c, path);
  CGContextStrokePath(c);
  for (int i = 0; i < 4; i++)
    if (v.press[i] > 0) {
      CGContextSaveGState(c);
      CGContextClipToRect(c, arms[i]);
      color(c, blend(rim, pressedRim, v.press[i]), YES);
      CGContextAddPath(c, path);
      CGContextStrokePath(c);
      CGContextRestoreGState(c);
    }
  CGFloat centers[][2] = {{p.x, a.origin.y + ry * .5},
                          {p.x, CGRectGetMaxY(a) - ry * .5},
                          {a.origin.x + rx * .5, p.y},
                          {CGRectGetMaxX(a) - rx * .5, p.y}};
  for (int i = 0; i < 4; i++) {
    CGFloat dx = i == 2   ? -1
                 : i == 3 ? 1
                          : 0,
            dy = i == 0   ? -1
                 : i == 1 ? 1
                          : 0,
            s = arm * .22;
    CGPoint tip =
        CGPointMake(centers[i][0] + dx * s * .6, centers[i][1] + dy * s * .6);
    for (int pass = 0; pass < 2; pass++) {
      uint32_t ink = pass ? label : fade(inkShadow, 1.75);
      CGFloat weight = pass ? 1.75 : 3.75;
      line(c, CGPointMake(tip.x - dx * s - dy * s, tip.y - dy * s + dx * s),
           tip, ink, weight);
      line(c, tip,
           CGPointMake(tip.x - dx * s + dy * s, tip.y - dy * s - dx * s), ink,
           weight);
    }
  }
  CGPathRelease(path);
}
void nj_draw_touch_control(CGContextRef c, NSUInteger i, CGRect b,
                           NjTouchVisual v, uint32_t family, BOOL swapped,
                           CGFloat deadzone) {
  CGContextSetLineCap(c, kCGLineCapRound);
  CGContextSetLineJoin(c, kCGLineJoinRound);
  CGPoint p = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
  CGFloat size = MIN(b.size.width, b.size.height), level = v.press[0];
  if (i < 2) {
    CGFloat base = size / 2 - 1.5, knob = size * .2;
    glow(c, p, base, base, level);
    disc(c, p, base, base, fill, blend(rim, pressedRim, level), 0);
    circle(c, p.x, p.y, base * .86, 0x44000000, 0);
    circle(c, p.x, p.y, base * .86,
           blend(fade(rim, .42), pressedRim, level * .6), 1.2);
    circle(c, p.x, p.y, base * .62, fade(rim, .22), 1);
    for (int n = 0; n < 4; n++) {
      CGFloat dx = n == 0   ? 1
                   : n == 2 ? -1
                            : 0,
              dy = n == 1   ? 1
                   : n == 3 ? -1
                            : 0;
      line(c, CGPointMake(p.x + dx * base * .73, p.y + dy * base * .73),
           CGPointMake(p.x + dx * base * .85, p.y + dy * base * .85),
           fade(label, .65), 1.65);
    }
    CGFloat mag = MIN(1, hypot(v.x, v.y));
    if (mag > 0) {
      CGFloat angle = atan2(-v.y, v.x) * 180 / M_PI, sweep = 30 + 60 * mag;
      arc(c, p.x, p.y, base - .75, base - .75, angle - sweep / 2, sweep,
          pressedRim, 1.5 + 1 + 2 * mag);
      arc(c, p.x, p.y, base * .86, base * .86, angle - sweep * .42, sweep * .84,
          fade(pressedRim, .55 * mag), 1.5);
    }
    CGPoint origin =
        v.active ? CGPointMake(b.origin.x + v.origin_x, b.origin.y + v.origin_y)
                 : p;
    if (deadzone > 0)
      circle(c, origin.x, origin.y, MAX(3, deadzone * size * .3),
             fade(label, .7), 1);
    CGPoint k = CGPointMake(origin.x + v.x * base, origin.y - v.y * base);
    CGFloat off = hypot(k.x - p.x, k.y - p.y);
    if (off > base && off > 0) {
      k.x = p.x + (k.x - p.x) / off * base;
      k.y = p.y + (k.y - p.y) / off * base;
    }
    CGFloat active = MAX(level, v.active ? .35 : 0);
    disc(c, k, knob, knob, blend(fade(fill, 1.8), pressedFill, active),
         v.active ? pressedRim : blend(rim, pressedRim, level), 1.5 * level);
    CGFloat kr = knob - 1.5 * level;
    if (v.flags & (i ? 0x80 : 0x40))
      text(i ? @"R3" : @"L3", k, kr * .7);
    else {
      circle(c, k.x, k.y, kr * .70, 0x44000000, 0);
      uint32_t ink = v.active || level > 0
                         ? blend(fade(rim, .55), pressedRim, MAX(level, .65))
                         : fade(rim, .55);
      circle(c, k.x, k.y, kr * .7, ink, 1.35);
      circle(c, k.x, k.y, kr * .44, fade(rim, .30), 1);
      circle(c, k.x, k.y, MAX(2, kr * .09), ink, 0);
    }
    return;
  }
  if (i == 2) {
    cross(c, b, v);
    return;
  }
  if (i == 3 || i >= 16 && i <= 19) {
    CGFloat points[][2] = {{.5, .78}, {.78, .5}, {.22, .5}, {.5, .22}};
    if (i == 3) {
      // Original face halo is behind every body and clipped out of all four.
      CGContextSaveGState(c);
      CGContextAddRect(c, CGContextGetClipBoundingBox(c));
      for (NSUInteger n = 0; n < 4; n++) {
        CGFloat x = b.origin.x + points[n][0] * b.size.width,
                y = b.origin.y + points[n][1] * b.size.height, r = size * .19;
        CGContextAddEllipseInRect(c, CGRectMake(x - r, y - r, r * 2, r * 2));
      }
      CGContextEOClip(c);
      for (NSUInteger n = 0; n < 4; n++)
        glow(c,
             CGPointMake(b.origin.x + points[n][0] * b.size.width,
                         b.origin.y + points[n][1] * b.size.height),
             size * .19, size * .19, v.press[n]);
      CGContextRestoreGState(c);
    }
    NSUInteger order[] = {0, 1, 2, 3};
    if (swapped) {
      order[0] = 1;
      order[1] = 0;
      order[2] = 3;
      order[3] = 2;
    }
    for (NSUInteger n = 0; n < (i == 3 ? 4 : 1); n++) {
      CGPoint at = i == 3
                       ? CGPointMake(b.origin.x + points[n][0] * b.size.width,
                                     b.origin.y + points[n][1] * b.size.height)
                       : p;
      CGFloat r = i == 3 ? size * .19 : size / 2 - 3,
              press = v.press[i == 3 ? n : 0];
      if (i == 3)
        disc(c, at, r, r, blend(fill, pressedFill, press),
             blend(rim, pressedRim, press), 1.5 * press);
      else
        button_disc(c, at, r, r, press);
      circle(c, at.x, at.y, (r - 1.5 * press) * .78,
             blend(fade(rim, .22), fade(pressedRim, .55), press), 1);
      glyph(c, family, i == 3 ? order[n] : i - 16, at, r - 1.5 * press);
    }
    return;
  }
  if (i >= 4 && i <= 7 || i == 13) {
    slab(c, CGRectInset(b, 3, 3), (MIN(b.size.width, b.size.height) - 6) / 2,
         level);
    CGFloat thickness = size - 6 - 3 * level;
    if (i == 13) {
      CGFloat h = thickness * .4, w = MIN((b.size.width - 6) * .5, h * 1.8);
      CGRect pad = CGRectMake(p.x - w / 2, p.y - h / 2, w, h);
      for (int pass = 0; pass < 2; pass++) {
        uint32_t ink = pass ? label : fade(inkShadow, 1.75);
        rounded(c, pad, h * .25, ink, pass ? 1.5 : 3.5);
        line(c, CGPointMake(p.x, p.y - h * .2), CGPointMake(p.x, p.y + h * .2),
             ink, pass ? 1.5 : 3.5);
      }
      return;
    }
    NSString *name =
        i == 13       ? @"Touchpad"
        : family == 1 ? (
                            @{@4 : @"L1",
                              @5 : @"R1",
                              @6 : @"L2",
                              @7 : @"R2"}[@(i)])
        : family == 2 ? (
                            @{@4 : @"L",
                              @5 : @"R",
                              @6 : @"ZL",
                              @7 : @"ZR"}[@(i)])
                      : (
                            @{@4 : @"LB",
                              @5 : @"RB",
                              @6 : @"LT",
                              @7 : @"RT"}[@(i)]);
    text(name, p,
         MIN(thickness * .42,
             (b.size.width - 6) * .8 / (MAX(1, name.length) * .65)));
    return;
  }
  if (i >= 20) {
    CGRect rect = CGRectInset(b, 3, 3);
    slab(c, rect,
         MIN(size * .07 / .34, MIN(rect.size.width, rect.size.height) / 2),
         level);
    CGFloat dx = i == 22   ? -1
                 : i == 23 ? 1
                           : 0,
            dy = i == 20   ? -1
                 : i == 21 ? 1
                           : 0,
            s = MIN(rect.size.width, rect.size.height) * .22;
    CGPoint tip = CGPointMake(p.x + dx * s * .6, p.y + dy * s * .6);
    for (int pass = 0; pass < 2; pass++) {
      uint32_t ink = pass ? label : fade(inkShadow, 1.75);
      CGFloat weight = pass ? 1.75 : 3.75;
      line(c, CGPointMake(tip.x - dx * s - dy * s, tip.y - dy * s + dx * s),
           tip, ink, weight);
      line(c, tip,
           CGPointMake(tip.x - dx * s + dy * s, tip.y - dy * s - dx * s), ink,
           weight);
    }
    return;
  }
  CGFloat rx = b.size.width / 2 - 3, ry = b.size.height / 2 - 3;
  button_disc(c, p, rx, ry, level);
  CGFloat r = MIN(rx, ry) - 1.5 * level, g = r * .42;
  if (i == 8 || i == 9) {
    text(i == 8 ? @"L3" : @"R3", p, r * .7);
    return;
  }
  for (int pass = 0; pass < 2; pass++) {
    uint32_t ink = pass ? label : fade(inkShadow, 1.75);
    CGFloat weight = pass ? 1.75 : 3.75;
    if (i == 11) {
      for (int n = -1; n <= 1; n++)
        line(c, CGPointMake(p.x - g * .75, p.y + n * g * .5),
             CGPointMake(p.x + g * .75, p.y + n * g * .5), ink, weight);
    } else if (i == 10) {
      CGFloat w = g * 1.1, h = g * .85, o = g * .35;
      CGRect front = CGRectMake(p.x - w / 2 + o, p.y - h / 2 + o, w, h);
      rounded(c, front, g * .15, ink, weight);
      line(c, CGPointMake(front.origin.x, CGRectGetMaxY(front) - 2 * o),
           CGPointMake(front.origin.x - 2 * o, CGRectGetMaxY(front) - 2 * o),
           ink, weight);
      line(c, CGPointMake(front.origin.x - 2 * o, CGRectGetMaxY(front) - 2 * o),
           CGPointMake(front.origin.x - 2 * o, front.origin.y - 2 * o), ink,
           weight);
      line(c, CGPointMake(front.origin.x - 2 * o, front.origin.y - 2 * o),
           CGPointMake(CGRectGetMaxX(front) - 2 * o, front.origin.y - 2 * o),
           ink, weight);
      line(c, CGPointMake(CGRectGetMaxX(front) - 2 * o, front.origin.y - 2 * o),
           CGPointMake(CGRectGetMaxX(front) - 2 * o, front.origin.y), ink,
           weight);
    } else {
      line(c, CGPointMake(p.x - g * .8, p.y - g * .05),
           CGPointMake(p.x, p.y - g * .8), ink, weight);
      line(c, CGPointMake(p.x, p.y - g * .8),
           CGPointMake(p.x + g * .8, p.y - g * .05), ink, weight);
      line(c, CGPointMake(p.x - g * .55, p.y - g * .25),
           CGPointMake(p.x - g * .55, p.y + g * .7), ink, weight);
      line(c, CGPointMake(p.x - g * .55, p.y + g * .7),
           CGPointMake(p.x + g * .55, p.y + g * .7), ink, weight);
      line(c, CGPointMake(p.x + g * .55, p.y + g * .7),
           CGPointMake(p.x + g * .55, p.y - g * .25), ink, weight);
    }
  }
}
