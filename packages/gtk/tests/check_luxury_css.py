#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Verify GTK 3 and GTK 4 Plasma Fusion CSS cascade, alignment, transitions, and contrast."""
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
BREEZE_GTK3_CSS = '/usr/share/themes/Breeze/gtk-3.0/gtk.css'

BEZIER = 'cubic-bezier(0.22, 1, 0.36, 1)'
PRIMARY_BG = '@theme_selected_bg_color_breeze'
PRIMARY_FG = '@theme_selected_fg_color_breeze'
DESTRUCTIVE_STOPS = ('#ac1e26', '#96171f')
DESTRUCTIVE_FG = '#ffffff'
FORBIDDEN_SAPPHIRE_HEX = ('#2f6fdf', '#3271df', '#2864cc', '#2052ab', '#265ec2', '#1f50a6')
IDENT_RE = re.compile(r'[A-Za-z_-][A-Za-z0-9_-]*')


class CssNode:
    """Simulated widget node in a GTK CSS tree path for cascade resolution."""

    def __init__(self, tag, classes=(), states=(), node_id=None):
        self.tag = tag
        self.classes = frozenset(classes)
        self.states = frozenset(states)
        self.node_id = node_id


class CompoundSelector:
    """Parsed CSS compound selector (type, ids, classes, attrs, pseudos, :not()s)."""

    def __init__(self, tag=None, ids=(), classes=(), attrs=(), pseudos=(), nots=(), pseudo_elems=()):
        self.tag = tag
        self.ids = tuple(ids)
        self.classes = tuple(classes)
        self.attrs = tuple(attrs)
        self.pseudos = tuple(pseudos)
        self.nots = tuple(nots)
        self.pseudo_elems = tuple(pseudo_elems)

    def specificity(self):
        a = len(self.ids)
        b = len(self.classes) + len(self.attrs) + len(self.pseudos)
        c = (1 if self.tag and self.tag != '*' else 0) + len(self.pseudo_elems)
        for neg in self.nots:
            na, nb, nc = neg.specificity()
            a += na
            b += nb
            c += nc
        return (a, b, c)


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


def parse_compound(sel, pos, allow_not=True):
    """Parse a single CSS compound selector starting at pos; return (CompoundSelector, new_pos)."""
    n = len(sel)
    tag = None
    ids = []
    classes = []
    attrs = []
    pseudos = []
    nots = []
    pseudo_elems = []

    if pos < n and sel[pos] == '*':
        tag = '*'
        pos += 1
    elif pos < n and (sel[pos].isalpha() or sel[pos] in ('_', '-')):
        m = IDENT_RE.match(sel, pos)
        tag = m.group(0)
        pos = m.end()

    start_pos = pos
    while pos < n:
        ch = sel[pos]
        if ch.isspace() or ch in ('>', '+', '~'):
            break
        if ch == '#':
            m = IDENT_RE.match(sel, pos + 1)
            if not m:
                raise AssertionError('Invalid ID selector in %r at %d' % (sel, pos))
            ids.append(m.group(0))
            pos = m.end()
        elif ch == '.':
            m = IDENT_RE.match(sel, pos + 1)
            if not m:
                raise AssertionError('Invalid class selector in %r at %d' % (sel, pos))
            classes.append(m.group(0))
            pos = m.end()
        elif ch == '[':
            end = sel.find(']', pos + 1)
            if end < 0:
                raise AssertionError('Unclosed attribute selector in %r' % sel)
            attrs.append(sel[pos + 1:end].strip())
            pos = end + 1
        elif ch == ':':
            if pos + 1 < n and sel[pos + 1] == ':':
                m = IDENT_RE.match(sel, pos + 2)
                if not m:
                    raise AssertionError('Invalid pseudo-element in %r at %d' % (sel, pos))
                pseudo_elems.append('::' + m.group(0))
                pos = m.end()
                continue
            m = IDENT_RE.match(sel, pos + 1)
            if not m:
                raise AssertionError('Invalid pseudo-class in %r at %d' % (sel, pos))
            pname = m.group(0)
            pos = m.end()
            if pos < n and sel[pos] == '(':
                depth = 1
                arg_start = pos + 1
                pos += 1
                while pos < n and depth > 0:
                    if sel[pos] == '(':
                        depth += 1
                    elif sel[pos] == ')':
                        depth -= 1
                    pos += 1
                if depth != 0:
                    raise AssertionError('Unclosed %s( in %r' % (pname, sel))
                arg = sel[arg_start:pos - 1].strip()
                if pname == 'not':
                    if not allow_not:
                        raise AssertionError('Nested :not() is invalid in GTK CSS: %r' % sel)
                    if not arg or ',' in arg or any(c.isspace() or c in ('>', '+', '~') for c in arg):
                        raise AssertionError('GTK CSS :not() requires single simple selector: %r' % sel)
                    inner, end_inner = parse_compound(arg, 0, allow_not=False)
                    if end_inner != len(arg):
                        raise AssertionError('Trailing tokens inside :not(): %r' % sel)
                    simple_count = (
                        (1 if inner.tag is not None else 0)
                        + len(inner.ids)
                        + len(inner.classes)
                        + len(inner.attrs)
                        + len(inner.pseudos)
                    )
                    if simple_count != 1 or inner.pseudo_elems:
                        raise AssertionError('GTK CSS :not() requires exactly one simple selector: %r' % sel)
                    nots.append(inner)
                else:
                    pseudos.append(':%s(%s)' % (pname, arg))
            else:
                pseudos.append(':' + pname)
        else:
            raise AssertionError('Unexpected token %r in selector %r at %d' % (ch, sel, pos))

    if tag is None and pos == start_pos:
        raise AssertionError('Empty compound selector in %r at %d' % (sel, pos))
    return CompoundSelector(tag, ids, classes, attrs, pseudos, nots, pseudo_elems), pos


def parse_selector(sel):
    """Parse a complex CSS selector into [(combinator, CompoundSelector), ...]."""
    s = sel.strip()
    n = len(s)
    pos = 0
    chain = []
    comb = None
    while pos < n:
        comp, pos = parse_compound(s, pos)
        chain.append((comb, comp))
        while pos < n and s[pos].isspace():
            pos += 1
        if pos >= n:
            break
        if s[pos] in ('>', '+', '~'):
            comb = s[pos]
            pos += 1
            while pos < n and s[pos].isspace():
                pos += 1
            if pos >= n:
                raise AssertionError('Trailing combinator in selector %r' % sel)
        else:
            comb = ' '
    if not chain:
        raise AssertionError('Empty selector')
    return chain


def selector_specificity(parsed):
    """Return CSS (a, b, c) specificity tuple for a parsed selector."""
    a = b = c = 0
    for _, comp in parsed:
        ca, cb, cc = comp.specificity()
        a += ca
        b += cb
        c += cc
    return (a, b, c)


def compound_matches(comp, node):
    """Return True if CompoundSelector matches CssNode."""
    if comp.tag is not None and comp.tag != '*' and comp.tag != node.tag:
        return False
    if any(i != node.node_id for i in comp.ids):
        return False
    if any(c not in node.classes for c in comp.classes):
        return False
    if any(p not in node.states for p in comp.pseudos):
        return False
    for neg in comp.nots:
        if compound_matches(neg, node):
            return False
    return True


def selector_matches(parsed, path):
    """Match a parsed complex selector right-to-left against a widget path [ancestor..., target]."""
    def match_at(sel_idx, node_idx):
        comb, comp = parsed[sel_idx]
        if not compound_matches(comp, path[node_idx]):
            return False
        if sel_idx == 0:
            return True
        if comb == '>':
            return node_idx > 0 and match_at(sel_idx - 1, node_idx - 1)
        if comb == ' ':
            for j in range(node_idx - 1, -1, -1):
                if match_at(sel_idx - 1, j):
                    return True
            return False
        raise AssertionError('Unsupported combinator %r in widget path matcher' % comb)

    return bool(path) and match_at(len(parsed) - 1, len(path) - 1)


def expand_box_values(vals):
    """Expand 1..4 CSS box values to (top, right, bottom, left)."""
    if len(vals) == 1:
        return (vals[0], vals[0], vals[0], vals[0])
    if len(vals) == 2:
        return (vals[0], vals[1], vals[0], vals[1])
    if len(vals) == 3:
        return (vals[0], vals[1], vals[2], vals[1])
    return (vals[0], vals[1], vals[2], vals[3])


def apply_decl(resolved, prop, val):
    """Apply a CSS declaration into resolved properties, expanding shorthands."""
    resolved[prop] = val
    if prop == 'border-radius':
        parts = split_top_level(val, ' ')
        tl, tr, br, bl = expand_box_values([p.strip() for p in parts if p.strip()])
        resolved['border-top-left-radius'] = tl
        resolved['border-top-right-radius'] = tr
        resolved['border-bottom-right-radius'] = br
        resolved['border-bottom-left-radius'] = bl
    elif prop in ('border-style', 'border-width', 'border-color'):
        suffix = prop.split('-', 1)[1]
        parts = [p.strip() for p in split_top_level(val, ' ') if p.strip()]
        t, r, b, l = expand_box_values(parts)
        resolved['border-top-' + suffix] = t
        resolved['border-right-' + suffix] = r
        resolved['border-bottom-' + suffix] = b
        resolved['border-left-' + suffix] = l
    elif prop == 'border':
        tokens = [p.strip() for p in split_top_level(val, ' ') if p.strip()]
        styles = {'none', 'hidden', 'dotted', 'dashed', 'solid', 'double', 'groove', 'ridge', 'inset', 'outset'}
        width, style, color = '0', 'none', None
        for tok in tokens:
            if tok in styles:
                style = tok
            elif tok == '0' or re.fullmatch(r'\d+(?:\.\d+)?(?:px|em|rem|mm|pt)', tok):
                width = tok
            else:
                color = tok
        for side in ('top', 'right', 'bottom', 'left'):
            resolved['border-%s-width' % side] = width
            resolved['border-%s-style' % side] = style
            if color is not None:
                resolved['border-%s-color' % side] = color
    elif prop == 'background':
        low = val.strip().lower()
        if low in ('none', 'transparent'):
            resolved['background-color'] = 'transparent'
            resolved['background-image'] = 'none'
        elif 'linear-gradient(' in low or 'radial-gradient(' in low or 'url(' in low:
            resolved['background-image'] = val
        else:
            resolved['background-color'] = val
            resolved['background-image'] = 'none'
    elif prop == 'outline':
        tokens = [p.strip() for p in split_top_level(val, ' ') if p.strip()]
        for tok in tokens:
            if tok in ('solid', 'dashed', 'dotted', 'none'):
                resolved['outline-style'] = tok
            elif re.fullmatch(r'\d+(?:\.\d+)?(?:px|em|rem)', tok):
                resolved['outline-width'] = tok
            else:
                resolved['outline-color'] = tok


def resolve_widget(rules, path):
    """Resolve matching CSS rules for path by exact (a, b, c) specificity and source order."""
    matches = []
    for idx, (sels, decls) in enumerate(rules):
        best = None
        for sel in sels:
            parsed = parse_selector(sel)
            if selector_matches(parsed, path):
                spec = selector_specificity(parsed)
                if best is None or spec > best[0]:
                    best = (spec, sel)
        if best is not None:
            matches.append((best[0], idx, best[1], decls))
    matches.sort(key=lambda item: (item[0], item[1]))
    resolved = {}
    for _, _, _, decls in matches:
        for k, v in decls.items():
            apply_decl(resolved, k, v)
    return resolved, matches


def parse_css(text, label):
    """Parse stripped CSS into (defines_dict, rules_list) and validate declaration & selector syntax."""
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
        for s in selectors:
            parse_selector(s)
        rules.append((selectors, decls))
        pos = end
    return defines, rules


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


def assert_is_flat_rest(props, ctx):
    """Verify cascade-resolved properties represent an unsculpted flat resting surface."""
    bg = props.get('background-color', 'transparent')
    if bg != 'transparent':
        raise AssertionError('%s: expected transparent resting background-color, got %r' % (ctx, bg))
    bimg = props.get('background-image', 'none')
    if bimg != 'none':
        raise AssertionError('%s: expected background-image: none at rest, got %r' % (ctx, bimg))
    bc = props.get('border-color', 'transparent')
    if bc != 'transparent':
        raise AssertionError('%s: expected transparent resting border-color, got %r' % (ctx, bc))
    sh = props.get('box-shadow', 'none')
    if sh != 'none':
        raise AssertionError('%s: expected box-shadow: none at rest, got %r' % (ctx, sh))


def assert_is_flat_hover(props, ctx):
    """Verify cascade-resolved headerbar/flat hover uses subtle wash without sculpted gradient."""
    bimg = props.get('background-image', 'none')
    if bimg != 'none':
        raise AssertionError('%s: expected background-image: none on flat hover, got %r' % (ctx, bimg))
    sh = props.get('box-shadow', 'none')
    if sh != 'none':
        raise AssertionError('%s: expected box-shadow: none on flat hover, got %r' % (ctx, sh))
    assert_contains_all(props.get('background-color', ''), ('alpha(@theme_fg_color_breeze, 0.08)',), ctx)


def assert_is_flat_active(props, ctx):
    """Verify cascade-resolved headerbar/flat active/checked uses subtle wash without sculpted shadow."""
    bimg = props.get('background-image', 'none')
    if bimg != 'none':
        raise AssertionError('%s: expected background-image: none on flat active/checked, got %r' % (ctx, bimg))
    sh = props.get('box-shadow', 'none')
    if sh != 'none':
        raise AssertionError('%s: expected box-shadow: none on flat active/checked, got %r' % (ctx, sh))
    assert_contains_all(props.get('background-color', ''), ('alpha(@theme_fg_color_breeze, 0.14)',), ctx)


def assert_is_sculpted_secondary(rules, path, ctx):
    """Verify widget path resolves to sculpted secondary button styling across states."""
    rest, _ = resolve_widget(rules, path)
    assert_contains_all(rest.get('background-image', ''), ('linear-gradient',), '%s rest shading' % ctx)
    assert_contains_all(rest.get('box-shadow', ''), ('inset 0 1px 0', '0 1px 2px'), '%s rest rim/shadow' % ctx)

    last = path[-1]
    hov_path = [*path[:-1], CssNode(last.tag, last.classes, last.states | {':hover'}, last.node_id)]
    hov, _ = resolve_widget(rules, hov_path)
    assert_contains_all(hov.get('background-image', ''), ('linear-gradient',), '%s hover shading' % ctx)
    assert_contains_all(hov.get('box-shadow', ''), ('inset 0 1px 0', '0 1px 2px'), '%s hover rim/shadow' % ctx)

    act_path = [*path[:-1], CssNode(last.tag, last.classes, last.states | {':hover', ':active'}, last.node_id)]
    act, _ = resolve_widget(rules, act_path)
    assert_contains_all(act.get('box-shadow', ''), ('inset 0 1px 3px',), '%s active depression' % ctx)


def assert_is_sculpted_primary_or_destructive(rules, path, stops, expected_fg, ctx):
    """Verify widget path resolves to primary (contrast-preserving) or destructive sculpted styling across states."""
    rest, _ = resolve_widget(rules, path)
    if stops is None:
        if rest.get('background-color') != PRIMARY_BG or rest.get('background-image') != 'none':
            raise AssertionError('%s rest must use contrast-preserving %s fill with background-image: none (got %r)' % (ctx, PRIMARY_BG, rest))
        assert_contains_all(rest.get('border-color', ''), (PRIMARY_BG, PRIMARY_FG), '%s rest foreground-aware border' % ctx)
        assert_contains_all(rest.get('box-shadow', ''), ('inset 0 1px 0', 'inset 0 -1px 0'), '%s rest bevel rims' % ctx)
    else:
        assert_contains_all(rest.get('background-image', ''), ('linear-gradient', *stops), '%s rest stops' % ctx)
        assert_contains_all(rest.get('box-shadow', ''), ('inset 0 1px 0',), '%s rest rim' % ctx)
    if rest.get('color', '').lower() != expected_fg.lower():
        raise AssertionError('%s: expected %s foreground, got %r' % (ctx, expected_fg, rest.get('color')))
    if rest.get('font-weight') != '800':
        raise AssertionError('%s: expected font-weight 800, got %r' % (ctx, rest.get('font-weight')))

    last = path[-1]
    hov_path = [*path[:-1], CssNode(last.tag, last.classes, last.states | {':hover'}, last.node_id)]
    hov, _ = resolve_widget(rules, hov_path)
    if stops is None:
        if hov.get('background-color') != PRIMARY_BG or hov.get('background-image') != 'none':
            raise AssertionError('%s hover must preserve %s fill without contrast-eroding shade (got %r)' % (ctx, PRIMARY_BG, hov))
    else:
        assert_contains_all(hov.get('background-image', ''), ('linear-gradient', *stops), '%s hover stops' % ctx)

    for st_name, st_flags in (('active', {':hover', ':active'}), ('checked', {':checked'})):
        st_path = [*path[:-1], CssNode(last.tag, last.classes, last.states | st_flags, last.node_id)]
        st_props, _ = resolve_widget(rules, st_path)
        assert_contains_all(st_props.get('box-shadow', ''), ('inset 0 1px 3px',), '%s %s depression' % (ctx, st_name))
        if stops is None:
            if st_props.get('background-color') != PRIMARY_BG or st_props.get('background-image') != 'none':
                raise AssertionError('%s %s must preserve %s fill without darkening (got %r)' % (ctx, st_name, PRIMARY_BG, st_props))
            assert_contains_all(st_props.get('border-color', ''), (PRIMARY_BG, PRIMARY_FG), '%s %s foreground-aware border' % (ctx, st_name))
            assert_contains_all(st_props.get('box-shadow', ''), ('inset 0 0 0 1px', PRIMARY_FG), '%s %s inner ring' % (ctx, st_name))


def assert_not_sculpted_and_not_10px(rules, path, ctx):
    """Verify widget path does not receive sculpted button gradient/shadow or 10px corners."""
    for extra in ((), (':hover',), (':active',)):
        last = path[-1]
        cur_path = [*path[:-1], CssNode(last.tag, last.classes, last.states | set(extra), last.node_id)]
        props, _ = resolve_widget(rules, cur_path)
        for corner in ('border-top-left-radius', 'border-top-right-radius', 'border-bottom-left-radius', 'border-bottom-right-radius'):
            if props.get(corner) == '10px':
                raise AssertionError('%s%s: must not inherit 10px %s' % (ctx, ''.join(extra), corner))
        if 'linear-gradient' in props.get('background-image', ''):
            raise AssertionError('%s%s: must not receive sculpted linear-gradient (%r)' % (ctx, ''.join(extra), props['background-image']))
        if 'inset 0 1px 0' in props.get('box-shadow', '') or '0 1px 2px' in props.get('box-shadow', ''):
            raise AssertionError('%s%s: must not receive sculpted box-shadow (%r)' % (ctx, ''.join(extra), props['box-shadow']))


def assert_disabled_shape(rules, path, expected_radius, ctx):
    """Verify :disabled widget keeps expected border-radius and never receives sculpted fills."""
    last = path[-1]
    cur_path = [*path[:-1], CssNode(last.tag, last.classes, last.states | {':disabled'}, last.node_id)]
    props, _ = resolve_widget(rules, cur_path)
    for corner in ('border-top-left-radius', 'border-top-right-radius', 'border-bottom-left-radius', 'border-bottom-right-radius'):
        if props.get(corner) != expected_radius:
            raise AssertionError('%s:disabled: expected %s %s, got %r' % (ctx, corner, expected_radius, props.get(corner)))
    if 'linear-gradient' in props.get('background-image', ''):
        raise AssertionError('%s:disabled: must not receive sculpted linear-gradient (%r)' % (ctx, props['background-image']))
    if 'inset 0 1px 0' in props.get('box-shadow', '') or '0 1px 2px' in props.get('box-shadow', ''):
        raise AssertionError('%s:disabled: must not receive sculpted box-shadow (%r)' % (ctx, props['box-shadow']))


def assert_linked_corners(rules, dir_cls, make_child_nodes, ctx):
    """Verify .linked outer corners stay 10px while inner seam corners square to 0."""
    box_node = CssNode('box', ('linked', dir_cls))
    expected_map = {
        'horizontal': {
            'first': (('10px', '0', '0', '10px'), (':first-child',)),
            'middle': (('0', '0', '0', '0'), ()),
            'last': (('0', '10px', '10px', '0'), (':last-child',)),
        },
        'vertical': {
            'first': (('10px', '10px', '0', '0'), (':first-child',)),
            'middle': (('0', '0', '0', '0'), ()),
            'last': (('0', '0', '10px', '10px'), (':last-child',)),
        },
    }
    corners = ('border-top-left-radius', 'border-top-right-radius', 'border-bottom-right-radius', 'border-bottom-left-radius')
    for pos_name, (exp, pos_states) in expected_map[dir_cls].items():
        path = [CssNode('window'), box_node, *make_child_nodes(pos_states)]
        props, matches = resolve_widget(rules, path)
        got = tuple(props.get(c) for c in corners)
        if got != exp:
            raise AssertionError('%s (%s %s) corners expected %r, got %r' % (ctx, dir_cls, pos_name, exp, got))
        for _, _, sel, decls in matches:
            if 'border' in decls or 'border-style' in decls:
                raise AssertionError('%s (%s %s) matched rule %r setting border/border-style shorthand' % (ctx, dir_cls, pos_name, sel))
            if 'border-right-style' in decls or 'border-bottom-style' in decls:
                raise AssertionError('%s (%s %s) matched rule %r overriding inner border-*-style' % (ctx, dir_cls, pos_name, sel))


def verify_cascade_contracts(label, rules, is_gtk4):
    """Verify exact CSS specificity cascade winners across real widget hierarchies."""
    # 1. Ordinary sculpted buttons (secondary, primary, destructive, text+image, combo)
    for cls_set in (('text-button',), ('image-button',), ('toggle',), ('text-button', 'image-button')):
        path = [CssNode('window'), CssNode('box'), CssNode('button', cls_set)]
        assert_is_sculpted_secondary(rules, path, '%s regular button.%s' % (label, '.'.join(cls_set)))
        p_rest, _ = resolve_widget(rules, path)
        if p_rest.get('border-radius') != '10px':
            raise AssertionError('%s regular button.%s: expected 10px radius, got %r' % (label, '.'.join(cls_set), p_rest.get('border-radius')))

    for kind, stops, fg in (('suggested-action', None, PRIMARY_FG), ('destructive-action', DESTRUCTIVE_STOPS, DESTRUCTIVE_FG)):
        path = [CssNode('window'), CssNode('box'), CssNode('button', ('text-button', kind))]
        assert_is_sculpted_primary_or_destructive(rules, path, stops, fg, '%s button.%s' % (label, kind))

    # 2. Headerbar flat buttons vs raised/suggested-action/destructive-action
    hdr_variants = [
        [CssNode('window'), CssNode('headerbar'), CssNode('button', ('text-button',))],
        [CssNode('window'), CssNode('headerbar'), CssNode('button', ('image-button',))],
        [CssNode('window'), CssNode('headerbar'), CssNode('button', ('toggle',))],
        [CssNode('window'), CssNode('headerbar'), CssNode('button', ('text-button', 'image-button'))],
        [CssNode('window'), CssNode('headerbar'), CssNode('button', ('toggle', 'popup'))],
    ]
    if is_gtk4:
        hdr_variants.append([CssNode('window'), CssNode('headerbar'), CssNode('menubutton'), CssNode('button', ('toggle', 'image-button'))])
        hdr_variants.append([
            CssNode('window'), CssNode('headerbar'), CssNode('menubutton', ('flat',)), CssNode('button', ('toggle', 'image-button')),
        ])

    for path in hdr_variants:
        desc = '%s %s' % (label, ' > '.join(n.tag + ('.' + '.'.join(sorted(n.classes)) if n.classes else '') for n in path[1:]))
        rest, _ = resolve_widget(rules, path)
        assert_is_flat_rest(rest, desc + ' rest')
        if rest.get('color') != 'inherit':
            raise AssertionError('%s rest: expected color: inherit, got %r' % (desc, rest.get('color')))

        last = path[-1]
        hov, _ = resolve_widget(rules, [*path[:-1], CssNode(last.tag, last.classes, last.states | {':hover'})])
        assert_is_flat_hover(hov, desc + ' :hover')

        act, _ = resolve_widget(rules, [*path[:-1], CssNode(last.tag, last.classes, last.states | {':hover', ':active'})])
        assert_is_flat_active(act, desc + ' :active')

        chk, _ = resolve_widget(rules, [*path[:-1], CssNode(last.tag, last.classes, last.states | {':checked'})])
        assert_is_flat_active(chk, desc + ' :checked')

    # Headerbar tagged raised / primary / destructive buttons remain sculpted
    assert_is_sculpted_secondary(
        rules,
        [CssNode('window'), CssNode('headerbar'), CssNode('button', ('text-button', 'raised'))],
        '%s headerbar button.raised' % label,
    )
    assert_is_sculpted_primary_or_destructive(
        rules,
        [CssNode('window'), CssNode('headerbar'), CssNode('button', ('text-button', 'suggested-action'))],
        None,
        PRIMARY_FG,
        '%s headerbar button.suggested-action' % label,
    )
    assert_is_sculpted_primary_or_destructive(
        rules,
        [CssNode('window'), CssNode('headerbar'), CssNode('button', ('text-button', 'destructive-action'))],
        DESTRUCTIVE_STOPS,
        DESTRUCTIVE_FG,
        '%s headerbar button.destructive-action' % label,
    )

    if is_gtk4:
        assert_is_sculpted_secondary(
            rules,
            [CssNode('window'), CssNode('headerbar'), CssNode('menubutton', ('raised',)), CssNode('button', ('toggle', 'image-button'))],
            '%s headerbar menubutton.raised > button' % label,
        )
        assert_is_sculpted_primary_or_destructive(
            rules,
            [CssNode('window'), CssNode('headerbar'), CssNode('menubutton', ('suggested-action',)), CssNode('button', ('toggle', 'image-button'))],
            None,
            PRIMARY_FG,
            '%s headerbar menubutton.suggested-action > button' % label,
        )
        assert_is_sculpted_primary_or_destructive(
            rules,
            [CssNode('window'), CssNode('headerbar'), CssNode('menubutton', ('destructive-action',)), CssNode('button', ('toggle', 'image-button'))],
            DESTRUCTIVE_STOPS,
            DESTRUCTIVE_FG,
            '%s headerbar menubutton.destructive-action > button' % label,
        )

        # 3. GTK 4 windowcontrols button (both plain .image-button and .close/.maximize/.minimize)
        assert_not_sculpted_and_not_10px(
            rules,
            [CssNode('window'), CssNode('headerbar'), CssNode('windowcontrols'), CssNode('button', ('image-button',))],
            '%s headerbar windowcontrols button.image-button' % label,
        )
        for wc_cls in ('close', 'maximize', 'minimize'):
            wc_path = [CssNode('window'), CssNode('headerbar'), CssNode('windowcontrols'), CssNode('button', ('image-button', wc_cls))]
            wc_props, wc_matches = resolve_widget(rules, wc_path)
            assert_not_sculpted_and_not_10px(rules, wc_path, '%s windowcontrols button.%s' % (label, wc_cls))
            if 'background-image' in wc_props or 'background-color' in wc_props:
                raise AssertionError('%s windowcontrols button.%s must not override Breeze icon/bg (%r)' % (label, wc_cls, wc_matches))
            if wc_props.get('border-radius') != '9999px':
                raise AssertionError('%s windowcontrols button.%s expected 9999px radius, got %r' % (label, wc_cls, wc_props.get('border-radius')))
            wc_hov, _ = resolve_widget(rules, [*wc_path[:-1], CssNode('button', ('image-button', wc_cls), (':hover',))])
            if 'alpha(' not in wc_hov.get('background-color', ''):
                raise AssertionError(
                    '%s windowcontrols button.%s:hover expected subtle circular wash, got %r'
                    % (label, wc_cls, wc_hov.get('background-color'))
                )

        # 4. GTK 4 menubutton ancestor classes (.suggested-action, .destructive-action, .flat, .circular, .pill, .osd)
        assert_is_sculpted_primary_or_destructive(
            rules,
            [CssNode('window'), CssNode('box'), CssNode('menubutton', ('suggested-action',)), CssNode('button', ('toggle', 'image-button'))],
            None,
            PRIMARY_FG,
            '%s menubutton.suggested-action > button.toggle.image-button' % label,
        )
        assert_is_sculpted_primary_or_destructive(
            rules,
            [CssNode('window'), CssNode('box'), CssNode('menubutton', ('destructive-action',)), CssNode('button', ('toggle', 'image-button'))],
            DESTRUCTIVE_STOPS,
            DESTRUCTIVE_FG,
            '%s menubutton.destructive-action > button.toggle.image-button' % label,
        )

        mb_flat_path = [CssNode('window'), CssNode('box'), CssNode('menubutton', ('flat',)), CssNode('button', ('toggle', 'image-button'))]
        mb_flat_rest, _ = resolve_widget(rules, mb_flat_path)
        assert_is_flat_rest(mb_flat_rest, '%s menubutton.flat > button rest' % label)
        if mb_flat_rest.get('border-radius') == '10px':
            raise AssertionError('%s menubutton.flat > button must not get 10px radius' % label)
        mb_flat_hov, _ = resolve_widget(rules, [*mb_flat_path[:-1], CssNode('button', ('toggle', 'image-button'), (':hover',))])
        assert_is_flat_hover(mb_flat_hov, '%s menubutton.flat > button :hover' % label)

        for shape_cls in ('circular', 'pill'):
            mb_shape_path = [CssNode('window'), CssNode('box'), CssNode('menubutton', (shape_cls,)), CssNode('button', ('toggle', 'image-button'))]
            assert_not_sculpted_and_not_10px(rules, mb_shape_path, '%s menubutton.%s > button' % (label, shape_cls))
            mb_shape_props, _ = resolve_widget(rules, mb_shape_path)
            if mb_shape_props.get('border-radius') != '9999px':
                raise AssertionError('%s menubutton.%s > button must keep 9999px radius, got %r' % (label, shape_cls, mb_shape_props.get('border-radius')))

        mb_osd_path = [CssNode('window'), CssNode('box'), CssNode('menubutton', ('osd',)), CssNode('button', ('toggle', 'image-button'))]
        assert_not_sculpted_and_not_10px(rules, mb_osd_path, '%s menubutton.osd > button' % label)
        mb_osd_props, _ = resolve_widget(rules, mb_osd_path)
        if mb_osd_props.get('color', '').lower() != '#ffffff' or 'rgba(20, 24, 39' not in mb_osd_props.get('background-color', ''):
            raise AssertionError('%s menubutton.osd > button must use dark translucent OSD fill and white ink' % label)

        mb_osd_circ = [CssNode('window'), CssNode('box'), CssNode('menubutton', ('osd', 'circular')), CssNode('button', ('toggle', 'image-button'))]
        mb_osd_circ_props, _ = resolve_widget(rules, mb_osd_circ)
        if mb_osd_circ_props.get('border-radius') != '9999px':
            raise AssertionError('%s menubutton.osd.circular > button must keep 9999px radius' % label)

        for shape_cls in ('circular', 'pill'):
            mb_pri_shape = [
                CssNode('window'), CssNode('box'), CssNode('menubutton', (shape_cls, 'suggested-action')), CssNode('button', ('toggle',)),
            ]
            assert_is_sculpted_primary_or_destructive(rules, mb_pri_shape, None, PRIMARY_FG, '%s menubutton.%s.suggested-action' % (label, shape_cls))
            mb_ps_props, _ = resolve_widget(rules, mb_pri_shape)
            if mb_ps_props.get('border-radius') != '9999px':
                raise AssertionError('%s menubutton.%s.suggested-action must keep 9999px radius' % (label, shape_cls))

        mb_flat_pri = [CssNode('window'), CssNode('box'), CssNode('menubutton', ('flat', 'suggested-action')), CssNode('button', ('toggle',))]
        mb_fp_props, _ = resolve_widget(rules, mb_flat_pri)
        assert_is_flat_rest(mb_fp_props, '%s menubutton.flat.suggested-action rest' % label)

        hdr_dd = [CssNode('window'), CssNode('headerbar'), CssNode('dropdown'), CssNode('button', ('toggle',))]
        hdr_dd_props, _ = resolve_widget(rules, hdr_dd)
        assert_is_flat_rest(hdr_dd_props, '%s headerbar dropdown > button' % label)

        linked_mb = [CssNode('window'), CssNode('box', ('linked', 'horizontal')), CssNode('menubutton'), CssNode('button', ('toggle',))]
        lmb_props, _ = resolve_widget(rules, linked_mb)
        for corner in ('border-top-left-radius', 'border-bottom-left-radius', 'border-top-right-radius', 'border-bottom-right-radius'):
            if lmb_props.get(corner) != '0':
                raise AssertionError('%s .linked > menubutton middle button must square %s to 0' % (label, corner))

        # Standalone dropdown & menubutton > button outside headerbar stay sculpted secondary; dropdown.flat stays flat
        assert_is_sculpted_secondary(
            rules,
            [CssNode('window'), CssNode('box'), CssNode('menubutton'), CssNode('button', ('toggle', 'image-button'))],
            '%s menubutton > button.toggle.image-button' % label,
        )
        dd_path = [CssNode('window'), CssNode('box'), CssNode('dropdown'), CssNode('button', ('toggle',))]
        assert_is_sculpted_secondary(rules, dd_path, '%s dropdown > button.toggle' % label)
        dd_rest, _ = resolve_widget(rules, dd_path)
        if dd_rest.get('border-radius') != '10px':
            raise AssertionError('%s dropdown > button.toggle expected 10px radius, got %r' % (label, dd_rest.get('border-radius')))

        dd_flat_path = [CssNode('window'), CssNode('box'), CssNode('dropdown', ('flat',)), CssNode('button', ('toggle',))]
        dd_flat_rest, _ = resolve_widget(rules, dd_flat_path)
        assert_is_flat_rest(dd_flat_rest, '%s dropdown.flat > button.toggle rest' % label)
        if dd_flat_rest.get('border-radius') != '6px':
            raise AssertionError('%s dropdown.flat > button.toggle expected 6px radius, got %r' % (label, dd_flat_rest.get('border-radius')))
        dd_flat_hov, _ = resolve_widget(rules, [*dd_flat_path[:-1], CssNode('button', ('toggle',), (':hover',))])
        assert_is_flat_hover(dd_flat_hov, '%s dropdown.flat > button.toggle :hover' % label)
        dd_flat_act, _ = resolve_widget(rules, [*dd_flat_path[:-1], CssNode('button', ('toggle',), (':hover', ':active'))])
        assert_is_flat_active(dd_flat_act, '%s dropdown.flat > button.toggle :active' % label)
        dd_flat_chk, _ = resolve_widget(rules, [*dd_flat_path[:-1], CssNode('button', ('toggle',), (':checked',))])
        assert_is_flat_active(dd_flat_chk, '%s dropdown.flat > button.toggle :checked' % label)

        dd_flat_pri = [CssNode('window'), CssNode('box'), CssNode('dropdown', ('flat', 'suggested-action')), CssNode('button', ('toggle',))]
        dd_fp_props, _ = resolve_widget(rules, dd_flat_pri)
        assert_is_flat_rest(dd_fp_props, '%s dropdown.flat.suggested-action rest' % label)
        if dd_fp_props.get('border-radius') != '6px':
            raise AssertionError('%s dropdown.flat.suggested-action expected 6px radius, got %r' % (label, dd_fp_props.get('border-radius')))

        # Disabled shape invariance for non-10px button variants
        assert_disabled_shape(rules, mb_osd_path, '6px', '%s menubutton.osd > button.toggle' % label)
        assert_disabled_shape(rules, mb_flat_path, '6px', '%s menubutton.flat > button.toggle' % label)
        assert_disabled_shape(rules, dd_flat_path, '6px', '%s dropdown.flat > button.toggle' % label)
        assert_disabled_shape(
            rules,
            [CssNode('window'), CssNode('headerbar'), CssNode('windowcontrols'), CssNode('button', ('image-button',))],
            '5px',
            '%s windowcontrols button.image-button' % label,
        )
    else:
        # GTK 3 titlebutton preservation
        tb_path = [CssNode('window'), CssNode('headerbar'), CssNode('button', ('image-button', 'titlebutton', 'close'))]
        tb_props, tb_matches = resolve_widget(rules, tb_path)
        assert_not_sculpted_and_not_10px(rules, tb_path, '%s headerbar button.titlebutton.close' % label)
        if 'background-image' in tb_props or 'background-color' in tb_props:
            raise AssertionError('%s button.titlebutton.close must not override Breeze icon/bg (%r)' % (label, tb_matches))

    # 5. Spinbutton step buttons and link buttons excluded from sculpted boxes and 10px corners
    sb_horiz = [CssNode('window'), CssNode('spinbutton', ('horizontal',)), CssNode('button', ('image-button',))]
    sb_vert = [CssNode('window'), CssNode('spinbutton', ('vertical',)), CssNode('button', ('image-button',))]
    assert_not_sculpted_and_not_10px(rules, sb_horiz, '%s spinbutton:not(.vertical) button.image-button' % label)
    assert_not_sculpted_and_not_10px(rules, sb_vert, '%s spinbutton.vertical button.image-button' % label)
    assert_disabled_shape(rules, sb_horiz, '0', '%s spinbutton:not(.vertical) button.image-button' % label)
    assert_disabled_shape(rules, sb_vert, '0', '%s spinbutton.vertical button.image-button' % label)
    assert_not_sculpted_and_not_10px(
        rules,
        [CssNode('window'), CssNode('spinbutton', ('horizontal',)), CssNode('button', ('image-button', 'up'))],
        '%s spinbutton:not(.vertical) button.image-button.up' % label,
    )
    assert_not_sculpted_and_not_10px(
        rules,
        [CssNode('window'), CssNode('box'), CssNode('button', ('text-button', 'link'))],
        '%s button.text-button.link' % label,
    )
    assert_not_sculpted_and_not_10px(
        rules,
        [CssNode('window'), CssNode('box'), CssNode('button', ('text-button',), (':link',))],
        '%s button.text-button:link' % label,
    )
    assert_not_sculpted_and_not_10px(
        rules,
        [CssNode('window'), CssNode('box'), CssNode('button', ('text-button',), (':visited',))],
        '%s button.text-button:visited' % label,
    )

    # 6. .linked inner seams & corner squaring (buttons, combobox, and GTK 4 dropdown / menubutton)
    for dir_cls in ('horizontal', 'vertical'):
        assert_linked_corners(
            rules,
            dir_cls,
            lambda st: [CssNode('button', ('text-button',), st)],
            '%s .linked > button.text-button' % label,
        )
        assert_linked_corners(
            rules,
            dir_cls,
            lambda st: [CssNode('combobox', states=st), CssNode('box'), CssNode('button', ('combo', 'toggle'))],
            '%s .linked > combobox > box > button.combo.toggle' % label,
        )
        if is_gtk4:
            assert_linked_corners(
                rules,
                dir_cls,
                lambda st: [CssNode('dropdown', states=st), CssNode('button', ('toggle',))],
                '%s .linked > dropdown > button.toggle' % label,
            )
            assert_linked_corners(
                rules,
                dir_cls,
                lambda st: [CssNode('menubutton', states=st), CssNode('button', ('toggle',))],
                '%s .linked > menubutton > button.toggle' % label,
            )

    if is_gtk4:
        # Check secondary vs primary vs destructive border sizing consistency (neither sets border-width/style)
        sec_props, _ = resolve_widget(rules, [CssNode('window'), CssNode('button', ('text-button',))])
        pri_props, _ = resolve_widget(rules, [CssNode('window'), CssNode('button', ('text-button', 'suggested-action'))])
        des_props, _ = resolve_widget(rules, [CssNode('window'), CssNode('button', ('text-button', 'destructive-action'))])
        for role_name, rprops in (('secondary', sec_props), ('primary', pri_props), ('destructive', des_props)):
            for bprop in ('border', 'border-style', 'border-width', 'border-top-style', 'border-top-width'):
                if bprop in rprops:
                    raise AssertionError('%s %s button must not set %s (breaks Breeze .linked / libadwaita sizing)' % (label, role_name, bprop))


def verify_common_contracts(label, raw_css, defines, rules, is_gtk4):
    """Assert visual tokens, corners, rims, elevation, focus rings, transitions, cascade, and contrast."""
    stripped = strip_comments(raw_css)
    check_balanced(stripped, label)

    if re.search(r'@media\b', stripped, re.I):
        raise AssertionError('%s: forbidden @media query found' % label)
    if is_gtk4 and '-gtk-outline-radius' in stripped:
        raise AssertionError('%s: GTK 4 CSS must not use -gtk-outline-radius' % label)
    for bad_hex in FORBIDDEN_SAPPHIRE_HEX:
        if bad_hex in stripped.lower():
            raise AssertionError('%s: hardcoded Sapphire hex %s must use dynamic @theme_selected_bg_color_breeze' % (label, bad_hex))

    # Cascade winner checks across all button, headerbar, windowcontrols, menubutton, spinbutton, link, and linked cases
    verify_cascade_contracts(label, rules, is_gtk4)

    # GTK 3 CSD window frame (14 px corners, Fusion dual-layer shadow, maximized/tiled excluded)
    # and GTK 4 libadwaita :root structural variables + Light mode surface hierarchy.
    if is_gtk4:
        root_props, _ = resolve_widget(rules, [CssNode('window', states=(':root',))])
        if root_props.get('--window-radius') != '14px':
            raise AssertionError('%s: :root must set --window-radius: 14px, got %r' % (label, root_props.get('--window-radius')))
        for var_name in (
            '--headerbar-shade-color',
            '--card-shade-color',
            '--sidebar-border-color',
            '--sidebar-shade-color',
            '--shade-color',
            '--success-bg-color',
            '--warning-bg-color',
        ):
            if var_name not in root_props:
                raise AssertionError('%s: :root missing libadwaita variable %s' % (label, var_name))
        # Verify Light mode resolves distinct surface tiers instead of collapsing onto flat #ffffff.
        light_env = breeze_env_from_scheme(os.path.join(SCHEMES_DIR, 'PlasmaFusionLight.colors'))
        win_l = eval_css_color('@window_bg_color', dict(light_env), defines)
        sb_l = eval_css_color('@sidebar_bg_color', dict(light_env), defines)
        ssb_l = eval_css_color('@secondary_sidebar_bg_color', dict(light_env), defines)
        card_l = eval_css_color('@card_bg_color', dict(light_env), defines)
        dlg_l = eval_css_color('@dialog_bg_color', dict(light_env), defines)
        if win_l == card_l or sb_l == card_l or sb_l == win_l or ssb_l == card_l or dlg_l == card_l:
            raise AssertionError(
                '%s: Light mode surface hierarchy collapsed (win=%r sb=%r ssb=%r dlg=%r card=%r)'
                % (label, win_l, sb_l, ssb_l, dlg_l, card_l)
            )
    else:
        # Chrome "Use GTK" WindowFrameProviderGtk and standard GTK 3 CSD window frame paths
        csd_dec, _ = resolve_widget(rules, [CssNode('window', ('background', 'csd')), CssNode('decoration')])
        if csd_dec.get('border-radius') != '14px':
            raise AssertionError('%s: window.background.csd > decoration expected 14px radius, got %r' % (label, csd_dec.get('border-radius')))
        assert_contains_all(csd_dec.get('box-shadow', ''), ('0 20px 46px', '0 4px 11px'), '%s CSD window dual shadow' % label)

        csd_bd, _ = resolve_widget(rules, [CssNode('window', ('background', 'csd')), CssNode('decoration', states=(':backdrop',))])
        if csd_bd.get('border-radius') != '14px':
            raise AssertionError('%s: CSD backdrop decoration expected 14px radius, got %r' % (label, csd_bd.get('border-radius')))
        assert_contains_all(csd_bd.get('box-shadow', ''), ('0 10px 28px',), '%s CSD backdrop shadow' % label)

        csd_hdr, _ = resolve_widget(rules, [CssNode('window', ('background', 'csd')), CssNode('headerbar', ('header-bar', 'titlebar'))])
        if csd_hdr.get('border-top-left-radius') != '14px' or csd_hdr.get('border-top-right-radius') != '14px':
            raise AssertionError('%s: CSD headerbar.titlebar expected 14px top corners, got %r' % (label, csd_hdr))

        for excl in ('maximized', 'tiled', 'tiled-top', 'tiled-bottom', 'tiled-left', 'tiled-right', 'fullscreen', 'solid-csd'):
            ex_dec, _ = resolve_widget(rules, [CssNode('window', ('background', 'csd', excl)), CssNode('decoration')])
            if ex_dec.get('border-radius') == '14px':
                raise AssertionError('%s: window.csd.%s > decoration must not inherit 14px radius' % (label, excl))
            ex_hdr, _ = resolve_widget(rules, [CssNode('window', ('background', 'csd', excl)), CssNode('headerbar', ('header-bar', 'titlebar'))])
            if ex_hdr.get('border-top-left-radius') == '14px':
                raise AssertionError('%s: window.csd.%s headerbar.titlebar must not inherit 14px top corners' % (label, excl))

        # Popup CSD windows must still get popup shadow, never the main window shadow
        pop_csd, _ = resolve_widget(rules, [CssNode('window', ('csd', 'popup')), CssNode('decoration')])
        assert_contains_all(pop_csd.get('box-shadow', ''), ('0 18px 44px', '0 3px 10px'), '%s .csd.popup decoration' % label)

    # Active switch track (contrast-preserving accent) + specular/bevel rims + white knob shadow
    sw_checked, _ = resolve_widget(rules, [CssNode('window'), CssNode('switch', states=(':checked',))])
    if sw_checked.get('background-color') != PRIMARY_BG or sw_checked.get('background-image') != 'none':
        raise AssertionError('%s checked switch must use contrast-preserving %s fill with background-image: none (got %r)' % (label, PRIMARY_BG, sw_checked))
    assert_contains_all(sw_checked.get('border-color', ''), (PRIMARY_BG, PRIMARY_FG), '%s checked switch foreground-aware border' % label)
    assert_contains_all(sw_checked.get('box-shadow', ''), ('inset 0 1px 0', 'inset 0 -1px 0'), '%s checked switch rims' % label)

    sw_slider, _ = resolve_widget(rules, [CssNode('window'), CssNode('switch'), CssNode('slider')])
    if sw_slider.get('background-color', '').lower() != '#ffffff' or '0 1px 3px' not in sw_slider.get('box-shadow', ''):
        raise AssertionError('%s: switch slider must stay white with contact shadow' % label)

    # 10 px corners on entries and spinbuttons
    for node in (CssNode('entry'), CssNode('spinbutton', ('horizontal',))):
        cprops, _ = resolve_widget(rules, [CssNode('window'), node])
        if cprops.get('border-radius') != '10px':
            raise AssertionError('%s: %s must have 10px border-radius, got %r' % (label, node.tag, cprops.get('border-radius')))

    # 14 px popover / menu elevation, dual ambient + contact shadow, top specular hairline
    if is_gtk4:
        pop_props, _ = resolve_widget(rules, [CssNode('popover'), CssNode('contents')])
        assert_contains_all(pop_props.get('border-radius', ''), ('14px',), '%s popover > contents radius' % label)
        if pop_props.get('padding') != '6px':
            raise AssertionError('%s: popover > contents must have padding: 6px, got %r' % (label, pop_props.get('padding')))
        assert_contains_all(
            pop_props.get('box-shadow', ''),
            ('inset 0 1px 0', '0 18px 44px', '0 3px 10px'),
            '%s popover > contents rim & dual shadow' % label,
        )
        item_props, _ = resolve_widget(rules, [CssNode('popover', ('menu',)), CssNode('modelbutton')])
        if item_props.get('border-radius') != '8px':
            raise AssertionError('%s: popover.menu modelbutton must keep 8px radius' % label)
        assert_transition(item_props, '100ms', '%s popover.menu modelbutton' % label)
        item_hov, _ = resolve_widget(rules, [CssNode('popover', ('menu',)), CssNode('modelbutton', states=(':hover',))])
        if item_hov.get('border-color') != 'transparent':
            raise AssertionError('%s: popover.menu modelbutton:hover must keep border-color: transparent' % label)
    else:
        menu_props, _ = resolve_widget(rules, [CssNode('menu')])
        assert_contains_all(menu_props.get('border-radius', ''), ('14px',), '%s menu radius' % label)
        assert_contains_all(menu_props.get('box-shadow', ''), ('inset 0 1px 0',), '%s menu specular rim' % label)

        pop_props, _ = resolve_widget(rules, [CssNode('popover', ('background',))])
        assert_contains_all(pop_props.get('border-radius', ''), ('14px',), '%s popover.background radius' % label)
        if pop_props.get('padding') != '6px':
            raise AssertionError('%s: popover.background must align padding: 6px with GTK 4, got %r' % (label, pop_props.get('padding')))
        assert_contains_all(
            pop_props.get('box-shadow', ''),
            ('inset 0 1px 0', '0 18px 44px', '0 3px 10px'),
            '%s popover.background rim & dual shadow' % label,
        )
        dec_props, _ = resolve_widget(rules, [CssNode('window', ('popup',)), CssNode('decoration')])
        assert_contains_all(
            dec_props.get('box-shadow', ''),
            ('0 18px 44px', '0 3px 10px'),
            '%s .popup decoration dual shadow' % label,
        )
        item_props, _ = resolve_widget(rules, [CssNode('menu'), CssNode('menuitem')])
        if item_props.get('border-radius') != '8px':
            raise AssertionError('%s: menu menuitem must keep 8px radius' % label)
        assert_transition(item_props, '100ms', '%s menu menuitem' % label)

        for p_path, p_desc in (
            ([CssNode('popover', ('menu',)), CssNode('modelbutton', states=(':hover',))], 'popover.menu modelbutton:hover'),
            ([CssNode('popover'), CssNode('modelbutton', ('flat',), (':hover',))], 'popover modelbutton.flat:hover'),
        ):
            mhov, _ = resolve_widget(rules, p_path)
            if mhov.get('border-color') != 'transparent':
                raise AssertionError('%s: %s must set border-color: transparent (got %r)' % (label, p_desc, mhov.get('border-color')))
            if mhov.get('border-radius') != '8px':
                raise AssertionError('%s: %s must keep border-radius: 8px (got %r)' % (label, p_desc, mhov.get('border-radius')))

    # 2 px offset Sapphire focus rings
    focus_states = (':focus', ':focus-visible') if is_gtk4 else (':focus',)
    focus_props, _ = resolve_widget(rules, [CssNode('window'), CssNode('button', ('text-button',), focus_states)])
    has_2px_solid = focus_props.get('outline-style') == 'solid' and focus_props.get('outline-width') == '2px'
    if not has_2px_solid:
        raise AssertionError('%s: focused button must define 2px solid focus ring (got %r)' % (label, focus_props))
    if focus_props.get('outline-offset') != '2px':
        raise AssertionError('%s: focused button must define outline-offset: 2px' % label)
    if '@theme_button_decoration_focus_breeze' not in focus_props.get('outline-color', ''):
        raise AssertionError('%s: focused button must use @theme_button_decoration_focus_breeze' % label)

    # Cubic-Bezier transitions on buttons, focus rings, switches, indicators, entries
    btn_trans, _ = resolve_widget(rules, [CssNode('window'), CssNode('button')])
    assert_transition(btn_trans, '100ms', '%s button' % label)
    assert_contains_all(btn_trans.get('transition', ''), ('outline-color', 'outline-offset'), '%s button focus transition' % label)

    entry_trans, _ = resolve_widget(rules, [CssNode('window'), CssNode('entry')])
    assert_transition(entry_trans, '100ms', '%s entry' % label)

    sw_trans, _ = resolve_widget(rules, [CssNode('window'), CssNode('switch')])
    assert_transition(sw_trans, '150ms', '%s switch' % label)
    assert_transition(sw_slider, '150ms', '%s switch slider' % label)

    chk_trans, _ = resolve_widget(rules, [CssNode('window'), CssNode('check')])
    assert_transition(chk_trans, '150ms', '%s check' % label)

    # WCAG >= 4.5:1 contrast across Dark, Light, and HighContrast color schemes
    verify_contrast(label, defines, rules, is_gtk4)


def assert_stops_contrast(fg_rgba, stops, env, defines, ctx, min_ratio=4.5):
    """Assert every background stop achieves >= min_ratio WCAG contrast against fg_rgba."""
    for stop in stops:
        rgba = eval_css_color(stop, env, defines)
        if rgba[3] < 1.0:
            for backdrop_name, backdrop in (('dark', (0.0, 0.0, 0.0, 1.0)), ('light', (255.0, 255.0, 255.0, 1.0))):
                r = contrast_ratio(fg_rgba, over_rgba(rgba, backdrop))
                if r < min_ratio:
                    raise AssertionError('%s stop %s over %s contrast %.2f < %.1f' % (ctx, stop, backdrop_name, r, min_ratio))
        else:
            r = contrast_ratio(fg_rgba, rgba)
            if r < min_ratio:
                raise AssertionError('%s stop %s contrast %.2f < %.1f' % (ctx, stop, r, min_ratio))


def verify_contrast(label, defines, rules, is_gtk4):
    """Verify >= 4.5:1 AA (and >= 7.0:1 AAA for HighContrast) across Dark, Light, HighContrast, and custom accents."""
    schemes = (
        ('Dark', os.path.join(SCHEMES_DIR, 'PlasmaFusionDark.colors')),
        ('Light', os.path.join(SCHEMES_DIR, 'PlasmaFusionLight.colors')),
        ('HighContrast', os.path.join(SCHEMES_DIR, 'PlasmaFusionHighContrast.colors')),
    )

    for sname, spath in schemes:
        env = breeze_env_from_scheme(spath)
        min_text_cr = 7.0 if sname == 'HighContrast' else 4.5

        # Primary, destructive, and secondary buttons (resolved across rest, hover, active)
        button_targets = [
            ('primary', [CssNode('window'), CssNode('button', ('text-button', 'suggested-action'))]),
            ('destructive', [CssNode('window'), CssNode('button', ('text-button', 'destructive-action'))]),
            ('secondary', [CssNode('window'), CssNode('button', ('text-button',))]),
        ]
        if is_gtk4:
            button_targets.extend([
                ('menubutton-primary', [CssNode('window'), CssNode('menubutton', ('suggested-action',)), CssNode('button', ('toggle', 'image-button'))]),
                ('menubutton-destructive', [CssNode('window'), CssNode('menubutton', ('destructive-action',)), CssNode('button', ('toggle', 'image-button'))]),
                ('menubutton-osd', [CssNode('window'), CssNode('menubutton', ('osd',)), CssNode('button', ('toggle', 'image-button'))]),
            ])

        for role_name, base_path in button_targets:
            base_props, _ = resolve_widget(rules, base_path)
            role_min = 4.5 if role_name == 'menubutton-osd' else min_text_cr
            for st_name, extra in (('rest', ()), ('hover', (':hover',)), ('active', (':hover', ':active')), ('checked', (':checked',))):
                last = base_path[-1]
                cur_path = [*base_path[:-1], CssNode(last.tag, last.classes, last.states | set(extra))]
                st_props, _ = resolve_widget(rules, cur_path)
                st_fg = eval_css_color(st_props.get('color', base_props['color']), env, defines)
                bimg = st_props.get('background-image', 'none')
                stops = extract_gradient_stops(bimg) if bimg != 'none' else [st_props['background-color']]
                assert_stops_contrast(st_fg, stops, env, defines, '%s (%s) %s %s' % (label, sname, role_name, st_name), min_ratio=role_min)

        # Headerbar flat buttons (rest, hover, active) against headerbar surface
        hdr_bg = env['theme_header_background_breeze']
        hdr_fg = env['theme_header_foreground_breeze']
        for st_name, extra in (('rest', ()), ('hover', (':hover',)), ('active', (':hover', ':active'))):
            hprops, _ = resolve_widget(rules, [CssNode('window'), CssNode('headerbar'), CssNode('button', ('text-button',), extra)])
            bg_expr = hprops.get('background-color', 'transparent')
            cell_bg = hdr_bg if bg_expr == 'transparent' else over_rgba(eval_css_color(bg_expr, env, defines), hdr_bg)
            r_hdr = contrast_ratio(hdr_fg, cell_bg)
            if r_hdr < min_text_cr:
                raise AssertionError('%s (%s) headerbar %s contrast %.2f < %.1f' % (label, sname, st_name, r_hdr, min_text_cr))

        # Entry text vs entry surface
        entry_fg = env['theme_text_color_breeze']
        entry_bg = env['theme_base_color_breeze']
        r_entry = contrast_ratio(entry_fg, entry_bg)
        if r_entry < min_text_cr:
            raise AssertionError('%s (%s) entry contrast %.2f < %.1f' % (label, sname, r_entry, min_text_cr))

        if is_gtk4:
            for surf_name, fg_key in (
                ('window_bg_color', 'window_fg_color'),
                ('sidebar_bg_color', 'sidebar_fg_color'),
                ('secondary_sidebar_bg_color', 'secondary_sidebar_fg_color'),
                ('card_bg_color', 'card_fg_color'),
                ('dialog_bg_color', 'dialog_fg_color'),
            ):
                s_bg = eval_css_color('@' + surf_name, dict(env), defines)
                s_fg = eval_css_color('@' + fg_key, dict(env), defines)
                r_surf = contrast_ratio(s_fg, s_bg)
                if r_surf < min_text_cr:
                    raise AssertionError('%s (%s) %s contrast %.2f < %.1f' % (label, sname, surf_name, r_surf, min_text_cr))

        # Menu/popover text and hover item text vs menu/popover surface
        if is_gtk4:
            pop_props, _ = resolve_widget(rules, [CssNode('popover'), CssNode('contents')])
            pop_bg = eval_css_color(pop_props['background-color'], env, defines)
            hover_paths = (
                ('popover.menu modelbutton:hover', [CssNode('popover', ('menu',)), CssNode('modelbutton', states=(':hover',))]),
            )
        else:
            pop_props, _ = resolve_widget(rules, [CssNode('menu')])
            pop_bg = eval_css_color(pop_props['background-color'], env, defines)
            hover_paths = (
                ('menu menuitem:hover', [CssNode('menu'), CssNode('menuitem', states=(':hover',))]),
                ('popover.menu modelbutton:hover', [CssNode('popover', ('menu',)), CssNode('modelbutton', states=(':hover',))]),
                ('popover modelbutton.flat:hover', [CssNode('popover'), CssNode('modelbutton', ('flat',), (':hover',))]),
            )

        r_menu = contrast_ratio(entry_fg, pop_bg)
        if r_menu < min_text_cr:
            raise AssertionError('%s (%s) menu surface contrast %.2f < %.1f' % (label, sname, r_menu, min_text_cr))

        for hdesc, hpath in hover_paths:
            hprops, _ = resolve_widget(rules, hpath)
            hover_fg = eval_css_color(hprops['color'], env, defines)
            hover_tint = eval_css_color(hprops['background-color'], env, defines)
            hover_bg = over_rgba(hover_tint, pop_bg)
            r_hover = contrast_ratio(hover_fg, hover_bg)
            if r_hover < min_text_cr:
                raise AssertionError('%s (%s) %s contrast %.2f < %.1f' % (label, sname, hdesc, r_hover, min_text_cr))

        # Focus ring >= 3.0:1 against window background
        r_focus = contrast_ratio(env['theme_button_decoration_focus_breeze'], env['theme_bg_color_breeze'])
        if r_focus < 3.0:
            raise AssertionError('%s (%s) focus ring contrast %.2f < 3.0' % (label, sname, r_focus))

    # Custom / wallpaper accent propagation: suggested-action and checked switch must follow
    # @theme_selected_bg_color_breeze / @theme_selected_fg_color_breeze and pass >= 4.5:1 AA.
    dark_base = breeze_env_from_scheme(os.path.join(SCHEMES_DIR, 'PlasmaFusionDark.colors'))
    custom_accents = (
        ('Teal', (29, 132, 124, 1.0), (255, 255, 255, 1.0)),
        ('Green', (37, 125, 68, 1.0), (255, 255, 255, 1.0)),
        ('Violet', (122, 75, 214, 1.0), (255, 255, 255, 1.0)),
        ('Pink', (194, 59, 122, 1.0), (255, 255, 255, 1.0)),
        ('Amber', (229, 160, 13, 1.0), (0, 0, 0, 1.0)),
        ('GrayDarkText', (128, 128, 128, 1.0), (0, 0, 0, 1.0)),
        ('NearThresholdDarkText', (120, 120, 120, 1.0), (0, 0, 0, 1.0)),
        ('NearThresholdLightText', (118, 118, 118, 1.0), (255, 255, 255, 1.0)),
    )
    for aname, bg_rgba, fg_rgba in custom_accents:
        aenv = dict(dark_base)
        aenv['theme_selected_bg_color_breeze'] = bg_rgba
        aenv['theme_selected_fg_color_breeze'] = fg_rgba
        targets = [('primary', [CssNode('window'), CssNode('button', ('text-button', 'suggested-action'))])]
        if is_gtk4:
            targets.append((
                'menubutton-primary',
                [CssNode('window'), CssNode('menubutton', ('suggested-action',)), CssNode('button', ('toggle', 'image-button'))],
            ))
        for tname, base_path in targets:
            base_props, _ = resolve_widget(rules, base_path)
            for st_name, extra in (('rest', ()), ('hover', (':hover',)), ('active', (':hover', ':active')), ('checked', (':checked',))):
                last = base_path[-1]
                cur_path = [*base_path[:-1], CssNode(last.tag, last.classes, last.states | set(extra))]
                st_props, _ = resolve_widget(rules, cur_path)
                st_fg = eval_css_color(st_props.get('color', base_props['color']), aenv, defines)
                bimg = st_props.get('background-image', 'none')
                stops = extract_gradient_stops(bimg) if bimg != 'none' else [st_props['background-color']]
                assert_stops_contrast(st_fg, stops, aenv, defines, '%s (custom %s) %s %s' % (label, aname, tname, st_name))
                if st_name == 'rest' and eval_css_color(stops[0], aenv, defines)[:3] != bg_rgba[:3]:
                    raise AssertionError('%s (custom %s): %s did not propagate custom accent' % (label, aname, tname))
        sw_props, _ = resolve_widget(rules, [CssNode('window'), CssNode('switch', states=(':checked',))])
        sw_bimg = sw_props.get('background-image', 'none')
        sw_stops = extract_gradient_stops(sw_bimg) if sw_bimg != 'none' else [sw_props['background-color']]
        assert_stops_contrast(fg_rgba, sw_stops, aenv, defines, '%s (custom %s) switch:checked' % (label, aname))
        if eval_css_color(sw_stops[0], aenv, defines)[:3] != bg_rgba[:3]:
            raise AssertionError('%s (custom %s): switch:checked did not propagate custom accent' % (label, aname))


def verify_parser_contracts():
    """Verify selector parser enforces GTK 3.24 single-simple-selector :not() rules."""
    for valid_sel in ('button:not(.flat)', 'button:not(:disabled)', 'button:not(label)', 'button:not(#id)'):
        parse_selector(valid_sel)
    for invalid_sel in (
        'button:not(.a.b)',
        'button:not(button.flat)',
        'button:not(.flat:hover)',
        'button:not(::before)',
        'button:not(.a, .b)',
        'button:not()',
    ):
        try:
            parse_selector(invalid_sel)
        except AssertionError:
            continue
        raise AssertionError('Expected parse_selector to reject compound/invalid :not() in %r' % invalid_sel)


def verify_gtk3_live_style_context():
    """Evaluate gtk-3.0/plasma-fusion.css through real GTK 3 GtkStyleContext + Breeze if available."""
    try:
        import gi
        gi.require_version('Gtk', '3.0')
        from gi.repository import Gtk
    except (ImportError, ValueError, AttributeError):
        return False
    if not Gtk.init_check([])[0]:
        return False

    env = breeze_env_from_scheme(os.path.join(SCHEMES_DIR, 'PlasmaFusionDark.colors'))
    color_lines = [
        '@define-color %s rgb(%d, %d, %d);' % (k, int(v[0]), int(v[1]), int(v[2]))
        for k, v in sorted(env.items())
    ]
    p_colors = Gtk.CssProvider()
    p_colors.load_from_data('\n'.join(color_lines).encode('utf-8'))

    p_user = Gtk.CssProvider()
    p_user.load_from_path(GTK3_CSS)

    p_theme = None
    if os.path.exists(BREEZE_GTK3_CSS):
        p_theme = Gtk.CssProvider()
        p_theme.load_from_path(BREEZE_GTK3_CSS)

    def eval_gtk3_ctx(nodes, state=Gtk.StateFlags.NORMAL, colors_provider=None):
        path = Gtk.WidgetPath()
        ctx = Gtk.StyleContext()
        for node in nodes:
            if len(node) == 2:
                tag, classes = node
                idx = path.append_type(Gtk.Button if tag == 'button' else Gtk.Widget)
                path.iter_set_object_name(idx, tag)
            else:
                tag, classes, sib_tags, sib_idx = node
                sibs = Gtk.WidgetPath()
                for st in sib_tags:
                    s_idx = sibs.append_type(Gtk.Button if st == 'button' else Gtk.Widget)
                    sibs.iter_set_object_name(s_idx, st)
                idx = path.append_with_siblings(sibs, sib_idx)
            for cls in classes:
                path.iter_add_class(idx, cls)
        ctx.set_path(path)
        ctx.set_state(state)
        if p_theme is not None:
            ctx.add_provider(p_theme, Gtk.STYLE_PROVIDER_PRIORITY_THEME)
        ctx.add_provider(colors_provider or p_colors, Gtk.STYLE_PROVIDER_PRIORITY_USER)
        ctx.add_provider(p_user, Gtk.STYLE_PROVIDER_PRIORITY_USER)
        return ctx

    def eval_gtk3(nodes, state=Gtk.StateFlags.NORMAL):
        ctx = eval_gtk3_ctx(nodes, state)
        return ctx.get_property('background-color', state), ctx.get_property('border-top-color', state)

    reg_bg, _ = eval_gtk3([('window', ()), ('button', ('text-button',))])
    if reg_bg.alpha <= 0.5:
        raise AssertionError('GTK 3 live StyleContext: regular button.text-button must be opaque, got %s' % reg_bg.to_string())

    for cls_set in (('text-button',), ('image-button',), ('toggle',), ('toggle', 'popup'), ('image-button', 'titlebutton', 'close')):
        hbg, hbc = eval_gtk3([('window', ()), ('headerbar', ()), ('button', cls_set)])
        if hbg.alpha != 0.0 or hbc.alpha != 0.0:
            raise AssertionError(
                'GTK 3 live StyleContext: headerbar button.%s must have transparent rest bg/border, got bg=%s border=%s'
                % ('.'.join(cls_set), hbg.to_string(), hbc.to_string())
            )

    hhov_bg, _ = eval_gtk3([('window', ()), ('headerbar', ()), ('button', ('text-button',))], state=Gtk.StateFlags.PRELIGHT)
    if not (0.0 < hhov_bg.alpha < 0.2):
        raise AssertionError('GTK 3 live StyleContext: headerbar button:hover expected subtle wash, got %s' % hhov_bg.to_string())

    hraised_bg, _ = eval_gtk3([('window', ()), ('headerbar', ()), ('button', ('text-button', 'raised'))])
    if hraised_bg.alpha <= 0.5:
        raise AssertionError('GTK 3 live StyleContext: headerbar button.raised must stay sculpted, got %s' % hraised_bg.to_string())

    hpri_bg, _ = eval_gtk3([('window', ()), ('headerbar', ()), ('button', ('text-button', 'suggested-action'))])
    if abs(hpri_bg.red * 255 - 47) > 1 or abs(hpri_bg.blue * 255 - 223) > 1:
        raise AssertionError('GTK 3 live StyleContext: headerbar button.suggested-action expected #2f6fdf, got %s' % hpri_bg.to_string())

    # Chrome "Use GTK" WindowFrameProviderGtk selector path: floating CSD gets 14 px, maximized stays 0.
    csd_dec_ctx = eval_gtk3_ctx([('window', ('background', 'csd')), ('decoration', ())])
    if csd_dec_ctx.get_property('border-radius', Gtk.StateFlags.NORMAL) != 14:
        raise AssertionError(
            'GTK 3 live StyleContext: window.background.csd > decoration expected 14px radius, got %r'
            % (csd_dec_ctx.get_property('border-radius', Gtk.StateFlags.NORMAL),)
        )
    csd_max_ctx = eval_gtk3_ctx([('window', ('background', 'csd', 'maximized')), ('decoration', ())])
    if csd_max_ctx.get_property('border-radius', Gtk.StateFlags.NORMAL) == 14:
        raise AssertionError('GTK 3 live StyleContext: maximized CSD decoration must not get 14px radius')
    csd_hdr_ctx = eval_gtk3_ctx([('window', ('background', 'csd')), ('headerbar', ('header-bar', 'titlebar'))])
    if csd_hdr_ctx.get_property('border-radius', Gtk.StateFlags.NORMAL) != 14:
        raise AssertionError(
            'GTK 3 live StyleContext: window.background.csd > headerbar.header-bar.titlebar expected 14px top radius, got %r'
            % (csd_hdr_ctx.get_property('border-radius', Gtk.StateFlags.NORMAL),)
        )

    # Custom accent propagation in live GTK 3 StyleContext
    teal_env = dict(env)
    teal_env['theme_selected_bg_color_breeze'] = (29, 132, 124, 1.0)
    p_teal = Gtk.CssProvider()
    p_teal.load_from_data(
        '\n'.join('@define-color %s rgb(%d, %d, %d);' % (k, int(v[0]), int(v[1]), int(v[2])) for k, v in sorted(teal_env.items())).encode('utf-8')
    )
    teal_ctx = eval_gtk3_ctx([('window', ()), ('button', ('text-button', 'suggested-action'))], colors_provider=p_teal)
    teal_bg = teal_ctx.get_property('background-color', Gtk.StateFlags.NORMAL)
    if abs(teal_bg.red * 255 - 29) > 1 or abs(teal_bg.green * 255 - 132) > 1 or abs(teal_bg.blue * 255 - 124) > 1:
        raise AssertionError('GTK 3 live StyleContext: custom Teal accent did not propagate, got %s' % teal_bg.to_string())

    # Near-threshold dark-text accent (#808080 on #000000) must preserve exact fill across active and checked
    gray_env = dict(env)
    gray_env['theme_selected_bg_color_breeze'] = (128, 128, 128, 1.0)
    gray_env['theme_selected_fg_color_breeze'] = (0, 0, 0, 1.0)
    p_gray = Gtk.CssProvider()
    p_gray.load_from_data(
        '\n'.join('@define-color %s rgb(%d, %d, %d);' % (k, int(v[0]), int(v[1]), int(v[2])) for k, v in sorted(gray_env.items())).encode('utf-8')
    )
    for st_label, st_flag in (('active', Gtk.StateFlags.ACTIVE), ('checked', Gtk.StateFlags.CHECKED)):
        gray_ctx = eval_gtk3_ctx([('window', ()), ('button', ('text-button', 'suggested-action'))], state=st_flag, colors_provider=p_gray)
        gray_bg = gray_ctx.get_property('background-color', st_flag)
        if abs(gray_bg.red * 255 - 128) > 1 or abs(gray_bg.green * 255 - 128) > 1 or abs(gray_bg.blue * 255 - 128) > 1:
            raise AssertionError(
                'GTK 3 live StyleContext: #808080 dark-text suggested-action:%s darkened fill, got %s' % (st_label, gray_bg.to_string())
            )

    for pop_nodes in (
        [('window', ()), ('popover', ('menu',)), ('modelbutton', ())],
        [('window', ()), ('popover', ()), ('modelbutton', ('flat',))],
    ):
        _, mb_bc = eval_gtk3(pop_nodes, state=Gtk.StateFlags.PRELIGHT)
        if mb_bc.alpha != 0.0:
            raise AssertionError('GTK 3 live StyleContext: %s:hover must have transparent border-color, got %s' % (pop_nodes, mb_bc.to_string()))

    sb_bg, _ = eval_gtk3([('window', ()), ('spinbutton', ('horizontal',)), ('button', ('image-button',))])
    if sb_bg.alpha != 0.0:
        raise AssertionError('GTK 3 live StyleContext: spinbutton step button must stay transparent, got %s' % sb_bg.to_string())

    sb_dis_ctx = eval_gtk3_ctx([('window', ()), ('spinbutton', ('horizontal',)), ('button', ('image-button',))], state=Gtk.StateFlags.INSENSITIVE)
    if sb_dis_ctx.get_property('border-radius', Gtk.StateFlags.INSENSITIVE) != 0:
        raise AssertionError('GTK 3 live StyleContext: disabled spinbutton step button must keep border-radius 0')

    lnk_bg, _ = eval_gtk3([('window', ()), ('button', ('text-button', 'link'))], state=Gtk.StateFlags.LINK)
    if lnk_bg.alpha != 0.0:
        raise AssertionError('GTK 3 live StyleContext: button.link must stay transparent, got %s' % lnk_bg.to_string())

    # .linked > combobox > box > button.combo.toggle (horizontal and vertical sibling paths)
    for dir_cls in ('horizontal', 'vertical'):
        for sib_idx, expected_tl in ((0, 10), (1, 0), (2, 0)):
            cb_ctx = eval_gtk3_ctx([
                ('window', ()),
                ('box', ('linked', dir_cls)),
                ('combobox', (), ('combobox', 'combobox', 'combobox'), sib_idx),
                ('box', ()),
                ('button', ('combo', 'toggle')),
            ])
            rad = cb_ctx.get_property('border-radius', Gtk.StateFlags.NORMAL)
            if rad != expected_tl:
                raise AssertionError(
                    'GTK 3 live StyleContext: .linked.%s > combobox[%d/3] > box > button.combo.toggle expected radius %d, got %r'
                    % (dir_cls, sib_idx + 1, expected_tl, rad)
                )

    # Real GtkComboBoxText (plain and with-entry) inside horizontal and vertical .linked GtkBox
    for with_entry in (False, True):
        for orient, dir_cls in ((Gtk.Orientation.HORIZONTAL, 'horizontal'), (Gtk.Orientation.VERTICAL, 'vertical')):
            win = Gtk.Window()
            box = Gtk.Box(orientation=orient)
            box.get_style_context().add_class('linked')
            cb = Gtk.ComboBoxText.new_with_entry() if with_entry else Gtk.ComboBoxText()
            cb.append_text('Item')
            cb.set_active(0)
            box.pack_start(Gtk.Button(label='A'), False, False, 0)
            box.pack_start(cb, False, False, 0)
            box.pack_start(Gtk.Button(label='B'), False, False, 0)
            win.add(box)
            box.show_all()
            found = []

            def collect_controls(widget):
                if isinstance(widget, (Gtk.Button, Gtk.Entry)):
                    sc = widget.get_style_context()
                    if p_theme is not None:
                        sc.add_provider(p_theme, Gtk.STYLE_PROVIDER_PRIORITY_THEME)
                    sc.add_provider(p_colors, Gtk.STYLE_PROVIDER_PRIORITY_USER - 1)
                    sc.add_provider(p_user, Gtk.STYLE_PROVIDER_PRIORITY_USER)
                    found.append(sc.get_property('border-radius', Gtk.StateFlags.NORMAL))
                elif isinstance(widget, Gtk.Container):
                    widget.forall(collect_controls)

            cb.forall(collect_controls)
            win.destroy()
            if not found or any(r != 0 for r in found):
                raise AssertionError(
                    'GTK 3 live GtkComboBox (entry=%s) inside .linked %s box expected border-radius 0, got %r'
                    % (with_entry, dir_cls, found)
                )

    return True


def main():
    verify_parser_contracts()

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

    live3 = verify_gtk3_live_style_context()
    rc3 = run_check_css('3.0', GTK3_CSS)
    rc4 = run_check_css('4.0', GTK4_CSS)
    print('check_luxury_css: ok (gtk-3.0 rc=%d live=%s, gtk-4.0 rc=%d)' % (rc3, live3, rc4))
    return 0


if __name__ == '__main__':
    sys.exit(main())
