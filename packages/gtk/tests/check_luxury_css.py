#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Verify GTK 3 and GTK 4 Plasma Fusion CSS alignment, transitions, syntax, and contrast."""
import colorsys
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
GTK_DIR = os.path.dirname(HERE)
ROOT = os.path.dirname(os.path.dirname(GTK_DIR))
CHECK_CSS = os.path.join(GTK_DIR, 'check_css.py')
SCHEMES_DIR = os.path.join(ROOT, 'packages', 'color-schemes')

GTK3_CSS = os.path.join(GTK_DIR, 'gtk-3.0', 'plasma-fusion.css')
GTK4_CSS = os.path.join(GTK_DIR, 'gtk-4.0', 'plasma-fusion.css')
ENTRY_CSS = os.path.join(GTK_DIR, 'gtk.css')

BEZIER = 'cubic-bezier(0.22, 1, 0.36, 1)'
PRIMARY_STOPS = ('#3271df', '#2864cc')
DESTRUCTIVE_STOPS = ('#d3424a', '#ba3038')


def strip_comments(text):
    """Strip /* ... */ CSS comments while checking for unclosed comment blocks."""
    out = []
    i = 0
    n = len(text)
    while i < n:
        if text[i:i + 2] == '/*':
            end = text.find('*/', i + 2)
            if end < 0:
                raise AssertionError('Unclosed CSS comment block')
            out.append('\n' * text[i:end + 2].count('\n'))
            i = end + 2
        else:
            out.append(text[i])
            i += 1
    return ''.join(out)


def check_balanced(text, label):
    """Verify balanced {}, (), and string quotes in comment-stripped CSS."""
    braces = 0
    parens = 0
    quote = None
    i = 0
    while i < len(text):
        ch = text[i]
        if quote:
            if ch == '\\':
                i += 2
                continue
            if ch == quote:
                quote = None
        else:
            if ch in ("'", '"'):
                quote = ch
            elif ch == '{':
                braces += 1
            elif ch == '}':
                braces -= 1
                if braces < 0:
                    raise AssertionError('%s: stray closing brace' % label)
            elif ch == '(':
                parens += 1
            elif ch == ')':
                parens -= 1
                if parens < 0:
                    raise AssertionError('%s: stray closing parenthesis' % label)
        i += 1
    if quote is not None:
        raise AssertionError('%s: unclosed string literal' % label)
    if braces != 0:
        raise AssertionError('%s: unbalanced braces (%d)' % (label, braces))
    if parens != 0:
        raise AssertionError('%s: unbalanced parentheses (%d)' % (label, parens))


def split_top_level(text, sep):
    """Split text by single-character sep outside parentheses and quotes."""
    parts = []
    cur = []
    parens = 0
    quote = None
    i = 0
    while i < len(text):
        ch = text[i]
        if quote:
            cur.append(ch)
            if ch == '\\' and i + 1 < len(text):
                cur.append(text[i + 1])
                i += 2
                continue
            if ch == quote:
                quote = None
        else:
            if ch in ("'", '"'):
                quote = ch
                cur.append(ch)
            elif ch == '(':
                parens += 1
                cur.append(ch)
            elif ch == ')':
                parens -= 1
                cur.append(ch)
            elif ch == sep and parens == 0:
                parts.append(''.join(cur))
                cur = []
            else:
                cur.append(ch)
        i += 1
    tail = ''.join(cur)
    if tail.strip():
        parts.append(tail)
    return parts


def parse_css(text, label):
    """Parse stripped CSS into (defines_dict, rules_list) and validate declaration syntax."""
    defines = {}
    rules = []
    pos = 0
    n = len(text)
    while pos < n:
        while pos < n and text[pos].isspace():
            pos += 1
        if pos >= n:
            break
        if text[pos] == '@':
            semi = text.find(';', pos)
            brace = text.find('{', pos)
            if semi != -1 and (brace == -1 or semi < brace):
                stmt = text[pos:semi].strip()
                m = re.match(r'^@define-color\s+([A-Za-z0-9_-]+)\s+(.+)$', stmt, re.S)
                if m:
                    defines[m.group(1)] = ' '.join(m.group(2).split())
                elif not re.match(r'^@import\s+', stmt):
                    raise AssertionError('%s: unsupported @ statement: %s' % (label, stmt))
                pos = semi + 1
                continue
            if brace != -1:
                at_head = text[pos:brace].strip()
                raise AssertionError('%s: forbidden @ block: %s' % (label, at_head))
            raise AssertionError('%s: malformed @ directive' % label)

        brace = text.find('{', pos)
        if brace < 0:
            trailing = text[pos:].strip()
            if trailing:
                raise AssertionError('%s: trailing tokens outside rule: %s' % (label, trailing))
            break
        sel_raw = text[pos:brace].strip()
        if not sel_raw:
            raise AssertionError('%s: empty selector block' % label)
        depth = 1
        end = brace + 1
        while end < n and depth > 0:
            if text[end] == '{':
                depth += 1
            elif text[end] == '}':
                depth -= 1
            end += 1
        if depth != 0:
            raise AssertionError('%s: unclosed rule block for %s' % (label, sel_raw))
        body = text[brace + 1:end - 1].strip()
        decls = {}
        for item in split_top_level(body, ';'):
            item = item.strip()
            if not item:
                continue
            if ':' not in item:
                raise AssertionError('%s: declaration missing colon in %r: %s' % (label, sel_raw, item))
            prop, val = item.split(':', 1)
            prop_name = prop.strip()
            val_text = ' '.join(val.split())
            if not re.fullmatch(r'(--|[A-Za-z-])[A-Za-z0-9_-]*', prop_name):
                raise AssertionError('%s: invalid property name %r in %r' % (label, prop_name, sel_raw))
            if not val_text:
                raise AssertionError('%s: empty value for %s in %r' % (label, prop_name, sel_raw))
            decls[prop_name] = val_text
        selectors = [s.strip() for s in split_top_level(sel_raw, ',') if s.strip()]
        rules.append((selectors, decls))
        pos = end
    return defines, rules


def find_rules(rules, predicate):
    """Return rule dicts whose selectors satisfy predicate(selector)."""
    return [decls for sels, decls in rules if any(predicate(s) for s in sels)]


def merged_props(rules, selector):
    """Merge declarations in cascade order for an exact selector string."""
    out = {}
    for sels, decls in rules:
        if selector in sels:
            out.update(decls)
    return out


def parse_scheme_colors(path):
    """Read a KDE .colors INI file into {group: {key: value}}."""
    groups = {}
    cur = None
    with open(path, encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            if line.startswith('['):
                cur = line[1:-1]
                groups.setdefault(cur, {})
                continue
            k, _, v = line.partition('=')
            groups[cur][k.strip()] = v.strip()
    return groups


def rgb_tuple_to_rgba(val):
    parts = [int(x) for x in val.split(',')[:3]]
    return (parts[0], parts[1], parts[2], 1.0)


def breeze_env_from_scheme(colors_path):
    """Build kde-gtk-config Breeze color definitions for a Plasma Fusion .colors file."""
    sc = parse_scheme_colors(colors_path)
    win = sc['Colors:Window']
    view = sc['Colors:View']
    btn = sc['Colors:Button']
    sel = sc['Colors:Selection']
    hdr = sc['Colors:Header']
    hdr_in = sc['Colors:Header][Inactive']
    return {
        'theme_bg_color_breeze': rgb_tuple_to_rgba(win['BackgroundNormal']),
        'theme_unfocused_bg_color_breeze': rgb_tuple_to_rgba(win['BackgroundNormal']),
        'theme_fg_color_breeze': rgb_tuple_to_rgba(win['ForegroundNormal']),
        'theme_base_color_breeze': rgb_tuple_to_rgba(view['BackgroundNormal']),
        'theme_text_color_breeze': rgb_tuple_to_rgba(view['ForegroundNormal']),
        'theme_button_background_normal_breeze': rgb_tuple_to_rgba(btn['BackgroundNormal']),
        'theme_button_foreground_normal_breeze': rgb_tuple_to_rgba(btn['ForegroundNormal']),
        'theme_button_decoration_focus_breeze': rgb_tuple_to_rgba(btn['DecorationFocus']),
        'theme_button_decoration_hover_breeze': rgb_tuple_to_rgba(btn['DecorationHover']),
        'theme_selected_bg_color_breeze': rgb_tuple_to_rgba(sel['BackgroundNormal']),
        'theme_selected_fg_color_breeze': rgb_tuple_to_rgba(sel['ForegroundNormal']),
        'theme_header_background_breeze': rgb_tuple_to_rgba(hdr['BackgroundNormal']),
        'theme_header_foreground_breeze': rgb_tuple_to_rgba(hdr['ForegroundNormal']),
        'theme_header_background_backdrop_breeze': rgb_tuple_to_rgba(hdr_in['BackgroundNormal']),
        'link_color_breeze': rgb_tuple_to_rgba(view['ForegroundLink']),
        'error_color_breeze': rgb_tuple_to_rgba(win['ForegroundNegative']),
        'success_color_breeze': rgb_tuple_to_rgba(win['ForegroundPositive']),
        'warning_color_breeze': rgb_tuple_to_rgba(win['ForegroundNeutral']),
        'insensitive_fg_color_breeze': (118, 121, 134, 1.0),
    }


def eval_css_color(expr, env, defines):
    """Evaluate a GTK CSS color expression (#hex, rgba, @var, shade, mix, alpha)."""
    s = expr.strip()
    if s.startswith('@'):
        name = s[1:]
        if name in env:
            return env[name]
        if name in defines:
            val = eval_css_color(defines[name], env, defines)
            env[name] = val
            return val
        raise AssertionError('Unknown color variable: %s' % s)
    if s.startswith('#'):
        hx = s[1:]
        if len(hx) == 3:
            hx = ''.join(c * 2 for c in hx)
        if len(hx) == 6:
            return (int(hx[0:2], 16), int(hx[2:4], 16), int(hx[4:6], 16), 1.0)
        raise AssertionError('Unsupported hex color: %s' % s)
    m = re.fullmatch(r'rgba\(\s*([^)]+)\s*\)', s)
    if m:
        parts = [p.strip() for p in m.group(1).split(',')]
        return (float(parts[0]), float(parts[1]), float(parts[2]), float(parts[3]))
    m = re.fullmatch(r'rgb\(\s*([^)]+)\s*\)', s)
    if m:
        parts = [p.strip() for p in m.group(1).split(',')]
        return (float(parts[0]), float(parts[1]), float(parts[2]), 1.0)
    m = re.fullmatch(r'(shade|mix|alpha)\((.*)\)', s)
    if m:
        fn = m.group(1)
        args = [a.strip() for a in split_top_level(m.group(2), ',')]
        if fn == 'shade':
            r, g, b, a = eval_css_color(args[0], env, defines)
            factor = float(args[1])
            h, l, sat = colorsys.rgb_to_hls(r / 255.0, g / 255.0, b / 255.0)
            l = max(0.0, min(1.0, l * factor))
            sat = max(0.0, min(1.0, sat * factor))
            rr, gg, bb = colorsys.hls_to_rgb(h, l, sat)
            return (round(rr * 255.0), round(gg * 255.0), round(bb * 255.0), a)
        if fn == 'mix':
            c1 = eval_css_color(args[0], env, defines)
            c2 = eval_css_color(args[1], env, defines)
            t = float(args[2])
            return (
                round(c1[0] * (1.0 - t) + c2[0] * t),
                round(c1[1] * (1.0 - t) + c2[1] * t),
                round(c1[2] * (1.0 - t) + c2[2] * t),
                c1[3] * (1.0 - t) + c2[3] * t,
            )
        if fn == 'alpha':
            r, g, b, a = eval_css_color(args[0], env, defines)
            return (r, g, b, a * float(args[1]))
    raise AssertionError('Unsupported color expression: %r' % expr)


def over_rgba(fg, bg):
    """Composite fg RGBA over opaque bg RGBA."""
    a = fg[3]
    return (fg[0] * a + bg[0] * (1.0 - a), fg[1] * a + bg[1] * (1.0 - a), fg[2] * a + bg[2] * (1.0 - a), 1.0)


def luminance(rgba):
    def ch(v):
        v /= 255.0
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4

    return 0.2126 * ch(rgba[0]) + 0.7152 * ch(rgba[1]) + 0.0722 * ch(rgba[2])


def contrast_ratio(a, b):
    la, lb = luminance(a), luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def extract_gradient_stops(bg_img):
    """Extract stop color arguments from a linear-gradient(...) value."""
    m = re.search(r'linear-gradient\((.*)\)', bg_img)
    if not m:
        return []
    args = [a.strip() for a in split_top_level(m.group(1), ',')]
    if args and (args[0].startswith('to ') or args[0].endswith('deg')):
        args = args[1:]
    stops = []
    for arg in args:
        cleaned = re.sub(r'\s+\d+(?:\.\d+)?%$', '', arg).strip()
        stops.append(cleaned)
    return stops


def run_check_css(version, css_path):
    """Run packages/gtk/check_css.py offscreen."""
    env = os.environ.copy()
    env.pop('DISPLAY', None)
    env.pop('WAYLAND_DISPLAY', None)
    proc = subprocess.run([sys.executable, '-B', CHECK_CSS, version, css_path], capture_output=True, text=True, env=env)
    if version == '3.0':
        if proc.returncode != 0:
            raise AssertionError('check_css.py 3.0 failed (%d): %s %s' % (proc.returncode, proc.stdout, proc.stderr))
    else:
        if proc.returncode not in (0, 2):
            raise AssertionError('check_css.py %s failed (%d): %s %s' % (version, proc.returncode, proc.stdout, proc.stderr))
    return proc.returncode


def assert_contains_all(haystack, needles, ctx):
    low = haystack.lower()
    for needle in needles:
        if needle.lower() not in low:
            raise AssertionError('%s: missing %r in %r' % (ctx, needle, haystack))


def assert_transition(decls, expected_ms, ctx):
    """Verify rule specifies cubic-bezier(0.22, 1, 0.36, 1) at expected_ms."""
    trans = decls.get('transition', '')
    tdur = decls.get('transition-duration', '')
    tfunc = decls.get('transition-timing-function', '')
    combined = '%s %s %s' % (trans, tdur, tfunc)
    if BEZIER not in combined:
        raise AssertionError('%s: missing %s transition curve (got %r)' % (ctx, BEZIER, combined.strip()))
    if expected_ms not in combined:
        raise AssertionError('%s: missing %s transition duration (got %r)' % (ctx, expected_ms, combined.strip()))


def strip_not_clauses(sel):
    """Strip :not(...) pseudo-classes so positive state checks ignore negations."""
    return re.sub(r':not\([^)]*\)', '', sel)


def is_resting_state(sel):
    """Return True when selector does not require :hover, :active, :checked, :focus, or :disabled."""
    core = strip_not_clauses(sel)
    return not any(st in core for st in (':hover', ':active', ':checked', ':focus', ':disabled'))


def has_state(sel, state):
    """Return True when selector explicitly matches a positive pseudo-state."""
    return state in strip_not_clauses(sel)


def verify_common_contracts(label, raw_css, defines, rules, is_gtk4):
    """Assert visual tokens, corners, rims, elevation, focus rings, and transitions."""
    stripped = strip_comments(raw_css)
    check_balanced(stripped, label)

    if re.search(r'@media\b', stripped, re.I):
        raise AssertionError('%s: forbidden @media query found' % label)
    if is_gtk4 and '-gtk-outline-radius' in stripped:
        raise AssertionError('%s: GTK 4 CSS must not use -gtk-outline-radius' % label)

    # 1. Primary & destructive gradient stops + specular rim + active depression
    primary_rules = [
        d for d in find_rules(rules, lambda s: 'button.suggested-action:not(.flat)' in s and is_resting_state(s))
        if 'background-image' in d
    ]
    if not primary_rules:
        raise AssertionError('%s: missing primary button.suggested-action rule' % label)
    primary_bg = primary_rules[0].get('background-image', primary_rules[0].get('background', ''))
    assert_contains_all(primary_bg, ('linear-gradient', *PRIMARY_STOPS), '%s primary button' % label)
    assert_contains_all(primary_rules[0].get('box-shadow', ''), ('inset 0 1px 0',), '%s primary specular rim' % label)

    destructive_rules = [
        d for d in find_rules(rules, lambda s: 'button.destructive-action:not(.flat)' in s and is_resting_state(s))
        if 'background-image' in d
    ]
    if not destructive_rules:
        raise AssertionError('%s: missing destructive button.destructive-action rule' % label)
    destructive_bg = destructive_rules[0].get('background-image', destructive_rules[0].get('background', ''))
    assert_contains_all(destructive_bg, ('linear-gradient', *DESTRUCTIVE_STOPS), '%s destructive button' % label)
    assert_contains_all(destructive_rules[0].get('box-shadow', ''), ('inset 0 1px 0',), '%s destructive specular rim' % label)

    for kind in ('suggested-action', 'destructive-action'):
        act_rules = find_rules(rules, lambda s, k=kind: ('button.%s:not(.flat)' % k) in s and has_state(s, ':active'))
        if not act_rules or 'inset 0 1px 3px' not in act_rules[0].get('box-shadow', ''):
            raise AssertionError('%s: missing pressed inset shadow on %s:active' % (label, kind))

    # 2. Secondary sculpted buttons (vertical gradient, specular rim, contact shadow, pressed state)
    sec_rules = [
        d for d in find_rules(rules, lambda s: 'button.text-button:not(.flat)' in s and is_resting_state(s))
        if 'background-image' in d
    ]
    if not sec_rules:
        raise AssertionError('%s: missing sculpted secondary button shading rule' % label)
    sec_props = sec_rules[0]
    assert_contains_all(sec_props.get('background-image', ''), ('linear-gradient',), '%s secondary button shading' % label)
    assert_contains_all(sec_props.get('box-shadow', ''), ('inset 0 1px 0', '0 1px 2px'), '%s secondary button rim and contact shadow' % label)

    sec_active = [
        d for d in find_rules(rules, lambda s: 'button.text-button:not(.flat)' in s and has_state(s, ':active'))
        if 'box-shadow' in d
    ]
    if not sec_active or 'inset 0 1px 3px' not in sec_active[0].get('box-shadow', ''):
        raise AssertionError('%s: missing pressed inset shadow on secondary button:active' % label)

    # 3. Active switch track shading + specular rim + white knob shadow
    sw_checked = find_rules(rules, lambda s: 'switch:checked:not(:disabled)' in s and not has_state(s, ':hover'))
    if not sw_checked:
        raise AssertionError('%s: missing switch:checked:not(:disabled) rule' % label)
    sw_bg = sw_checked[0].get('background-image', sw_checked[0].get('background', ''))
    assert_contains_all(sw_bg, ('linear-gradient', *PRIMARY_STOPS), '%s checked switch' % label)
    assert_contains_all(sw_checked[0].get('box-shadow', ''), ('inset 0 1px 0',), '%s checked switch rim' % label)

    sw_slider = merged_props(rules, 'switch slider')
    if sw_slider.get('background-color', '').lower() != '#ffffff' or '0 1px 3px' not in sw_slider.get('box-shadow', ''):
        raise AssertionError('%s: switch slider must stay white with contact shadow' % label)

    # 4. 10 px corners on sculpted buttons, entries, spinbuttons
    for needle in ('button.text-button:not(.flat)', 'entry', 'spinbutton:not(.vertical)'):
        corner_rules = find_rules(rules, lambda s, n=needle: n in s and is_resting_state(s))
        if not any(r.get('border-radius') == '10px' for r in corner_rules):
            raise AssertionError('%s: missing 10px border-radius for %s' % (label, needle))

    # 5. 14 px popover / menu elevation, dual ambient + contact shadow, top specular hairline
    if is_gtk4:
        pop_props = merged_props(rules, 'popover > contents')
        assert_contains_all(pop_props.get('border-radius', ''), ('14px',), '%s popover > contents radius' % label)
        assert_contains_all(
            pop_props.get('box-shadow', ''),
            ('inset 0 1px 0', '0 18px 44px', '0 3px 10px'),
            '%s popover > contents rim & dual shadow' % label,
        )
        item_props = merged_props(rules, 'popover.menu modelbutton')
        if item_props.get('border-radius') != '8px':
            raise AssertionError('%s: popover.menu modelbutton must keep 8px radius' % label)
        assert_transition(item_props, '100ms', '%s popover.menu modelbutton' % label)
    else:
        menu_props = merged_props(rules, 'menu')
        assert_contains_all(menu_props.get('border-radius', ''), ('14px',), '%s menu radius' % label)
        assert_contains_all(menu_props.get('box-shadow', ''), ('inset 0 1px 0',), '%s menu specular rim' % label)
        pop_props = merged_props(rules, 'popover.background')
        assert_contains_all(pop_props.get('border-radius', ''), ('14px',), '%s popover.background radius' % label)
        assert_contains_all(
            pop_props.get('box-shadow', ''),
            ('inset 0 1px 0', '0 18px 44px', '0 3px 10px'),
            '%s popover.background rim & dual shadow' % label,
        )
        dec_props = merged_props(rules, '.popup decoration')
        assert_contains_all(
            dec_props.get('box-shadow', ''),
            ('0 18px 44px', '0 3px 10px'),
            '%s .popup decoration dual shadow' % label,
        )
        item_props = merged_props(rules, 'menu menuitem')
        if item_props.get('border-radius') != '8px':
            raise AssertionError('%s: menu menuitem must keep 8px radius' % label)
        assert_transition(item_props, '100ms', '%s menu menuitem' % label)

    # 6. 2 px offset Sapphire focus rings
    focus_sel = 'button:focus:focus-visible' if is_gtk4 else 'button:focus'
    focus_props = merged_props(rules, focus_sel)
    outline_str = focus_props.get('outline', '')
    has_2px_solid = ('2px solid' in outline_str) or (
        focus_props.get('outline-style') == 'solid' and focus_props.get('outline-width') == '2px'
    )
    if not has_2px_solid:
        raise AssertionError('%s: %s must define 2px solid focus ring (got %r)' % (label, focus_sel, focus_props))
    if focus_props.get('outline-offset') != '2px':
        raise AssertionError('%s: %s must define outline-offset: 2px' % (label, focus_sel))
    if '@theme_button_decoration_focus_breeze' not in (outline_str + focus_props.get('outline-color', '')):
        raise AssertionError('%s: %s must use @theme_button_decoration_focus_breeze' % (label, focus_sel))

    # 7. Cubic-Bezier transitions on buttons, focus rings, switches, indicators, entries
    btn_trans = merged_props(rules, 'button')
    assert_transition(btn_trans, '100ms', '%s button' % label)
    assert_contains_all(btn_trans.get('transition', ''), ('outline-color', 'outline-offset'), '%s button focus transition' % label)

    entry_trans = merged_props(rules, 'entry')
    assert_transition(entry_trans, '100ms', '%s entry' % label)

    sw_trans = merged_props(rules, 'switch')
    assert_transition(sw_trans, '150ms', '%s switch' % label)
    assert_transition(sw_slider, '150ms', '%s switch slider' % label)

    chk_trans = merged_props(rules, 'check')
    assert_transition(chk_trans, '150ms', '%s check' % label)

    # 8. WCAG >= 4.5:1 contrast across Dark and Light color schemes
    verify_contrast(label, defines, rules, is_gtk4)


def assert_stops_contrast(fg_rgba, stops, env, defines, ctx):
    """Assert every background stop achieves >= 4.5:1 WCAG contrast against fg_rgba."""
    for stop in stops:
        r = contrast_ratio(fg_rgba, eval_css_color(stop, env, defines))
        if r < 4.5:
            raise AssertionError('%s stop %s contrast %.2f < 4.5' % (ctx, stop, r))


def verify_contrast(label, defines, rules, is_gtk4):
    """Verify >= 4.5:1 contrast for button, destructive, entry, and menu text colors."""
    schemes = (
        ('Dark', os.path.join(SCHEMES_DIR, 'PlasmaFusionDark.colors')),
        ('Light', os.path.join(SCHEMES_DIR, 'PlasmaFusionLight.colors')),
    )

    for sname, spath in schemes:
        env = breeze_env_from_scheme(spath)

        # Primary and destructive button stops vs foreground (rest, hover, active)
        for kind, role_name in (('suggested-action', 'primary'), ('destructive-action', 'destructive')):
            base_rule = [
                d for d in find_rules(rules, lambda s, k=kind: ('button.%s:not(.flat)' % k) in s and is_resting_state(s))
                if 'background-image' in d
            ][0]
            base_fg = eval_css_color(base_rule['color'], env, defines)
            assert_stops_contrast(base_fg, extract_gradient_stops(base_rule['background-image']), env, defines, '%s (%s) %s' % (label, sname, role_name))

            for state in (':hover', ':active'):
                state_rules = [
                    d for d in find_rules(rules, lambda s, k=kind, st=state: ('button.%s:not(.flat)' % k) in s and has_state(s, st))
                    if 'background-image' in d or 'background-color' in d
                ]
                if state_rules:
                    st = state_rules[0]
                    st_fg = eval_css_color(st.get('color', base_rule['color']), env, defines)
                    stops = extract_gradient_stops(st['background-image']) if 'background-image' in st else [st['background-color']]
                    assert_stops_contrast(st_fg, stops, env, defines, '%s (%s) %s%s' % (label, sname, role_name, state))

        # Secondary button resting, hover, and active/checked fills vs button foreground
        btn_fg = env['theme_button_foreground_normal_breeze']
        sec_rest = [
            d for d in find_rules(rules, lambda s: 'button.text-button:not(.flat)' in s and is_resting_state(s))
            if 'background-image' in d
        ][0]
        assert_stops_contrast(btn_fg, extract_gradient_stops(sec_rest['background-image']), env, defines, '%s (%s) secondary rest' % (label, sname))

        sec_hov = [
            d for d in find_rules(rules, lambda s: 'button.text-button:not(.flat)' in s and has_state(s, ':hover'))
            if 'background-image' in d
        ][0]
        assert_stops_contrast(btn_fg, extract_gradient_stops(sec_hov['background-image']), env, defines, '%s (%s) secondary hover' % (label, sname))

        sec_act = [
            d for d in find_rules(rules, lambda s: 'button.text-button:not(.flat)' in s and has_state(s, ':active'))
            if 'background-color' in d or 'background-image' in d
        ][0]
        act_stops = extract_gradient_stops(sec_act['background-image']) if 'background-image' in sec_act else [sec_act['background-color']]
        assert_stops_contrast(btn_fg, act_stops, env, defines, '%s (%s) secondary active' % (label, sname))

        # Entry text vs entry surface
        entry_fg = env['theme_text_color_breeze']
        entry_bg = env['theme_base_color_breeze']
        r_entry = contrast_ratio(entry_fg, entry_bg)
        if r_entry < 4.5:
            raise AssertionError('%s (%s) entry contrast %.2f < 4.5' % (label, sname, r_entry))

        # Menu/popover text and hover item text vs menu/popover surface
        pop_bg_expr = merged_props(rules, 'popover > contents').get('background-color', '@popover_bg_color') if is_gtk4 else merged_props(
            rules, 'menu'
        )['background-color']
        pop_bg = eval_css_color(pop_bg_expr, env, defines)
        r_menu = contrast_ratio(entry_fg, pop_bg)
        if r_menu < 4.5:
            raise AssertionError('%s (%s) menu surface contrast %.2f < 4.5' % (label, sname, r_menu))

        hover_sel = 'popover.menu modelbutton:hover' if is_gtk4 else 'menu menuitem:hover'
        hover_props = merged_props(rules, hover_sel)
        hover_fg = eval_css_color(hover_props['color'], env, defines)
        hover_tint = eval_css_color(hover_props['background-color'], env, defines)
        hover_bg = over_rgba(hover_tint, pop_bg)
        r_hover = contrast_ratio(hover_fg, hover_bg)
        if r_hover < 4.5:
            raise AssertionError('%s (%s) %s contrast %.2f < 4.5' % (label, sname, hover_sel, r_hover))

        # Focus ring >= 3.0:1 against window background
        r_focus = contrast_ratio(env['theme_button_decoration_focus_breeze'], env['theme_bg_color_breeze'])
        if r_focus < 3.0:
            raise AssertionError('%s (%s) focus ring contrast %.2f < 3.0' % (label, sname, r_focus))


def main():
    with open(ENTRY_CSS, encoding='utf-8') as f:
        entry_stripped = strip_comments(f.read())
    assert_contains_all(entry_stripped, ("@import 'colors.css';", "@import 'plasma-fusion.css';"), 'gtk.css')

    with open(GTK3_CSS, encoding='utf-8') as f:
        raw3 = f.read()
    with open(GTK4_CSS, encoding='utf-8') as f:
        raw4 = f.read()

    def3, rules3 = parse_css(strip_comments(raw3), 'gtk-3.0/plasma-fusion.css')
    def4, rules4 = parse_css(strip_comments(raw4), 'gtk-4.0/plasma-fusion.css')

    verify_common_contracts('gtk-3.0/plasma-fusion.css', raw3, def3, rules3, is_gtk4=False)
    verify_common_contracts('gtk-4.0/plasma-fusion.css', raw4, def4, rules4, is_gtk4=True)

    rc3 = run_check_css('3.0', GTK3_CSS)
    rc4 = run_check_css('4.0', GTK4_CSS)
    print('check_luxury_css: ok (gtk-3.0 rc=%d, gtk-4.0 rc=%d)' % (rc3, rc4))
    return 0


if __name__ == '__main__':
    sys.exit(main())
