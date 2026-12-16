/// Prépare le HTML d'un e-mail pour l'afficher comme Gmail : mise en page, couleurs, images, logos.
/// Sans scripts (un e-mail n'en exécute jamais), images intégrées (cid:) remplacées par leur contenu,
/// et une feuille de style minimale (fond blanc, police lisible, images qui ne débordent pas).
library;

/// Retire tout ce qui pourrait exécuter du code : balises script, attributs on…, liens javascript:.
String sanitizeMailHtml(String html) {
  var s = html;
  s = s.replaceAll(RegExp(r'<script\b[\s\S]*?</script\s*>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<script\b[^>]*>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<(iframe|object|embed|frameset|frame|base|meta\s+http-equiv\s*=\s*"?refresh)\b[^>]*>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'</(iframe|object|embed|frameset|frame)\s*>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'''\son[a-z]+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)''', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'''(href|src|action)\s*=\s*(["']?)\s*javascript:''', caseSensitive: false), r'$1=$2#');
  return s;
}

/// Remplace les images « cid: » (logos, photos collées dans le texte) par leur contenu.
String inlineCidImages(String html, Map<String, String> dataUris) {
  if (dataUris.isEmpty) return html;
  return html.replaceAllMapped(RegExp(r'''cid:([^"'\s>)]+)''', caseSensitive: false), (m) {
    final id = Uri.decodeComponent(m.group(1)!).replaceAll(RegExp(r'^<|>$'), '').toLowerCase();
    return dataUris[id] ?? m.group(0)!;
  });
}

/// Identifiants cid: utilisés dans le HTML (ces images sont dans le texte, pas en pièce jointe, comme Gmail).
Set<String> referencedCids(String html) => {
      for (final m in RegExp(r'''cid:([^"'\s>)]+)''', caseSensitive: false).allMatches(html))
        Uri.decodeComponent(m.group(1)!).replaceAll(RegExp(r'^<|>$'), '').toLowerCase(),
    };

const _style = '''
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light only">
<style>
html,body{background:#fff;}
body{margin:0;padding:14px 16px 96px;color:#202124;font-family:Roboto,"Segoe UI",Arial,Helvetica,sans-serif;font-size:15px;line-height:1.45;overflow-wrap:break-word;word-wrap:break-word;}
img{max-width:100%;height:auto;}
pre{white-space:pre-wrap;}
a{color:#1a73e8;}
blockquote{margin:8px 0 8px 4px;padding-left:10px;border-left:2px solid #dadce0;color:#5f6368;}
</style>
''';

/// Document complet prêt pour la page : HTML nettoyé, images intégrées, style de base.
String mailHtmlDocument(String html, {Map<String, String> cids = const {}}) {
  var s = inlineCidImages(sanitizeMailHtml(html), cids);
  final head = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(s);
  if (head != null) return s.replaceRange(head.end, head.end, _style);
  final htmlTag = RegExp(r'<html\b[^>]*>', caseSensitive: false).firstMatch(s);
  if (htmlTag != null) return s.replaceRange(htmlTag.end, htmlTag.end, '<head>$_style</head>');
  return '<!DOCTYPE html><html><head><meta charset="utf-8">$_style</head><body>$s</body></html>';
}

/// Script lancé après chargement : réduit un e-mail trop large à la largeur de l'écran
/// (comme Gmail) et renvoie la hauteur à donner à la vue.
const mailFitScript = '''
(function(){
  var b=document.body, d=document.documentElement;
  if(!b) return 0;
  b.style.zoom='';
  var vw=window.innerWidth||d.clientWidth, w=Math.max(d.scrollWidth,b.scrollWidth);
  if(vw>0 && w>vw+2){ b.style.zoom=(vw/w).toFixed(4); }
  // hauteur du contenu lui-même (pas de la fenêtre) : on mesure un repère placé tout en bas
  var end=document.getElementById('__fin__');
  if(!end){ end=document.createElement('div'); end.id='__fin__'; end.style.cssText='clear:both;height:0;'; b.appendChild(end); }
  var z=parseFloat(b.style.zoom)||1, r=end.getBoundingClientRect().bottom+window.scrollY;
  var p=parseFloat(getComputedStyle(b).paddingBottom)||0;
  return Math.ceil(r+p*z);
})();
''';
