import 'dart:convert';

/// A part of a prototype that was tapped.
class PickedPart {
  const PickedPart({required this.tag, this.open = '', this.text = '', this.screen = '', this.inside = ''});
  final String tag;
  final String open; // its opening tag
  final String text; // what can be read on it
  final String screen; // the data-screen it is on
  final String inside; // what can be read around it

  /// From what the page sent. The page was written by an AI: nothing in it is
  /// taken for granted.
  static PickedPart? of(Map<String, Object?> m) {
    String read(String key, int most) {
      final v = m[key];
      final s = v is String ? v.replaceAll(RegExp(r'\s+'), ' ').trim() : '';
      return s.length > most ? s.substring(0, most) : s;
    }

    final tag = read('tag', 30).toLowerCase();
    if (!RegExp(r'^[a-z][a-z0-9-]*$').hasMatch(tag)) return null;
    return PickedPart(tag: tag, open: read('open', 300), text: read('text', 80), screen: read('screen', 60), inside: read('inside', 120));
  }

  String get _screen => screen.isEmpty || screen.toLowerCase().endsWith('screen') ? screen : '$screen screen';

  String get label {
    final what = switch (tag) {
      'button' => 'Button',
      'a' => 'Link',
      'input' || 'select' || 'textarea' => 'Field',
      'img' || 'svg' => 'Picture',
      'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6' => 'Heading',
      'li' || 'tr' => 'Row',
      'p' || 'span' || 'label' => 'Text',
      _ => 'Part',
    };
    final said = text.length > 30 ? '${text.substring(0, 30).trimRight()}…' : text;
    return '$what${said.isEmpty ? '' : ' “$said”'}${screen.isEmpty ? '' : ' on $screen'}';
  }

  /// [what] to change, for this part alone. It is an ordinary message, so
  /// Resend, Edit and a refresh keep it.
  String request(String what) => '$what\n\nChange only this part${screen.isEmpty ? '' : ' of the $_screen'}, and nothing else that looks like it:\n'
      '$open${text.isEmpty ? '' : '$text</$tag>'}'
      '${inside.isEmpty || inside == text ? '' : '\nIt is inside: $inside'}';
}

const _views = ['empty', 'error', 'loading'];

/// The views besides the normal one that a page has.
List<String> viewsIn(String html) {
  final found = {for (final m in RegExp('data-view\\s*=\\s*["\']?(\\w+)', caseSensitive: false).allMatches(html)) m[1]!.toLowerCase()};
  return [for (final v in _views) if (found.contains(v)) v];
}

List<String> viewsMissing(String html) => [for (final v in _views) if (!viewsIn(html).contains(v)) v];

String listOf(List<String> all) => all.length < 2 ? all.join() : '${all.take(all.length - 1).join(', ')} and ${all.last}';

/// Asks for [views] in a way that the app can switch between.
String viewsRequest(List<String> views) {
  const what = {
    'empty': '- empty: nothing to show yet, with a short message and what to do next',
    'error': '- error: it could not be loaded, with a clear message and a "Try again" button',
    'loading': '- loading: grey placeholder shapes where the content will be',
  };
  return 'Add the ${listOf(views)} view${views.length == 1 ? '' : 's'} to each screen that shows data (lists, tables, details):\n'
      '${[for (final v in views) what[v]].join('\n')}\n'
      'In each of those screens, put the content that changes in <div data-view="normal">, and next to it ${listOf([for (final v in views) '<div data-view="$v" style="display:none">'])}. '
      'Keep the header and the navigation outside them. The normal view stays exactly as it is now. Don\'t add buttons to switch the views: the app does that.';
}

/// Added to a page in the preview. Marks the part under the mouse and sends it
/// when tapped; shows one of the views. Runs before the page's own scripts.
/// It sends the app one end of a channel, marked with [id]: the app can't look
/// at the window of a sandboxed page, not even to tell two of them apart.
String previewTools(String id) => '<script>(() => {\n  const id = ${jsonEncode(id)};$_previewTools';

const _previewTools = r'''
  const app = parent, was = new WeakMap(), {port1: line, port2: theirs} = new MessageChannel();
  const say = (kind, data) => line.postMessage({kind, ...data});
  const cut = (s, n) => (s || '').replace(/\s+/g, ' ').trim().slice(0, n);
  let picking = false, view = '', touched = false, frame;
  const showView = () => {
    if (!view && !touched) return;
    touched = true;
    const groups = new Map();
    for (const e of document.querySelectorAll('[data-view]')) groups.set(e.parentNode, [...(groups.get(e.parentNode) || []), e]);
    for (const g of groups.values()) {
      const now = g.some((e) => e.dataset.view === view) ? view : 'normal';
      for (const e of g) {
        if (!was.has(e)) was.set(e, e.style.display === 'none' ? '' : e.style.display);
        const on = e.dataset.view === now;
        if (on) e.removeAttribute('hidden');
        e.style.display = on ? was.get(e) : 'none';
      }
    }
  };
  const part = (e) => {
    const t = e.target;
    if (!(t instanceof Element) || t === document.documentElement || t === document.body) return null;
    return t.closest('button, a, label, select, svg') || t;
  };
  const mark = (e) => {
    const r = e && e.getBoundingClientRect();
    if (!frame) {
      frame = document.createElement('div');
      frame.style.cssText = 'all:initial;position:fixed;z-index:2147483647;pointer-events:none;border:2px solid #E5484D;background:rgba(229,72,77,.12);border-radius:3px;box-sizing:border-box';
    }
    if (!r) return frame.remove();
    if (!frame.isConnected) document.documentElement.append(frame);
    Object.assign(frame.style, {left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px'});
  };
  const hold = (e) => { if (picking) { e.preventDefault(); e.stopImmediatePropagation(); } };
  for (const type of ['pointerdown', 'pointerup', 'mousedown', 'mouseup', 'touchstart', 'touchend', 'submit']) addEventListener(type, (e) => { if (picking) e.stopImmediatePropagation(); }, true);
  addEventListener('mousemove', (e) => { if (picking) mark(part(e)); }, true);
  addEventListener('scroll', () => { if (picking) mark(null); }, true);
  addEventListener('click', (e) => {
    if (!picking) { if (view) setTimeout(showView); return; }
    hold(e);
    const t = part(e);
    if (!t) return;
    const alone = t.cloneNode(false);
    for (const a of [...alone.attributes]) if (a.value.length > 120) alone.setAttribute(a.name, a.value.slice(0, 60) + '…');
    const up = t.parentElement, screen = t.closest('section[data-screen], main[data-screen], div[data-screen]');
    say('picked', {
      tag: t.tagName.toLowerCase(),
      open: alone.outerHTML.replace(new RegExp('</' + t.tagName + '>$', 'i'), ''),
      text: cut(t.innerText, 80),
      screen: screen ? cut(screen.dataset.screen, 60) : '',
      inside: up && up !== document.body && up !== screen ? cut(up.innerText, 120) : '',
    });
  }, true);
  addEventListener('keydown', (e) => { if (picking && e.key === 'Escape') { hold(e); say('cancelled', {}); } }, true);
  line.onmessage = (e) => {
    ({picking, view} = e.data);
    if (!picking) mark(null);
    document.documentElement.style.cursor = picking ? 'crosshair' : '';
    showView();
  };
  addEventListener('DOMContentLoaded', () => app.postMessage({njCanvasTools: id}, '*', [theirs]));
  document.currentScript.remove();
})()</script>''';

/// Added to a page that is to be printed: every screen on a page of its own,
/// as wide and high as the device, then the browser's print window.
String printTools(String id, {required int width, required int height, required String title}) => '''
<script>(() => {
  const app = parent, title = ${jsonEncode(title).replaceAll('<', r'\u003c')};
  addEventListener('afterprint', () => app.postMessage({njCanvasTools: ${jsonEncode(id)}}, '*'));
  addEventListener('load', async () => {
    await Promise.race([document.fonts.ready, new Promise((r) => setTimeout(r, 3000))]);
    const css = document.createElement('style');
    css.textContent = '@page{size:${width}px ${height}px;margin:0}' + $_printCss;
    document.head.append(css);
    ($_layOut)();
    document.title = title;
    setTimeout(() => print(), 300);
  });
  document.currentScript.remove();
})()</script>''';

const _printCss = r"""'html,body{margin:0!important;padding:0!important;height:auto!important;overflow:visible!important}*{-webkit-print-color-adjust:exact!important;print-color-adjust:exact!important;animation-duration:0s!important;animation-delay:0s!important;transition:none!important}'""";

const _layOut = r'''() => {
      const set = (e, styles) => { for (const [k, v] of Object.entries(styles)) e.style.setProperty(k, v, 'important'); };
      const hidden = (e) => getComputedStyle(e).display === 'none';
      const screens = [...document.querySelectorAll('section[data-screen], main[data-screen], div[data-screen]')].filter((e) => !e.parentElement.closest('[data-screen]'));
      if (screens.length > 1) {
        // What the page itself adds to the screen that is shown, such as "active".
        const now = screens.find((e) => !hidden(e)), rest = screens.filter((e) => e !== now);
        const live = now ? [...now.classList].filter((c) => !rest.some((e) => e.classList.contains(c))) : [];
        for (const e of rest) {
          e.removeAttribute('hidden');
          e.removeAttribute('aria-hidden');
          e.classList.add(...live);
          if (e.style.display === 'none') e.style.display = now ? now.style.display : '';
          e.classList.remove('hidden');
          if (hidden(e)) set(e, {display: 'block'});
        }
        for (const s of screens) for (let e = s.parentElement; e && e !== document.body; e = e.parentElement) {
          set(e, {display: 'block', position: 'static', width: 'auto', 'max-width': 'none', height: 'auto', 'min-height': '0', 'max-height': 'none', overflow: 'visible', margin: '0', padding: '0', border: '0', 'border-radius': '0', 'box-shadow': 'none', transform: 'none'});
        }
        set(document.body, {display: 'block'});
        for (const [i, s] of screens.entries()) {
          // The transform keeps a fixed footer in its own screen.
          set(s, {position: 'relative', inset: 'auto', transform: 'translateZ(0)', opacity: '1', visibility: 'visible', width: '100%', 'max-width': 'none', height: 'auto', 'min-height': '100vh', 'max-height': 'none', overflow: 'visible', margin: '0', 'box-sizing': 'border-box'});
          if (i) set(s, {'break-before': 'page'});
        }
      }
      for (const e of document.body.querySelectorAll('*')) {
        if (/auto|scroll/.test(getComputedStyle(e).overflowY) && e.scrollHeight > e.clientHeight + 4) set(e, {height: 'auto', 'max-height': 'none', overflow: 'visible'});
      }
    }''';
