#!/usr/bin/env python3
"""يجمّع الصفحات الأربع (ملفات HTML مستقلة) من المصادر في src/."""
import pathlib, sys
root = pathlib.Path(__file__).parent
src = root / 'src'
out = root / 'dist'
out.mkdir(exist_ok=True)
rd = lambda p: (src / p).read_text(encoding='utf-8') if (src / p).exists() else ''
tpl = rd('template.html')
SB = '<script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.45.4/dist/umd/supabase.min.js"></script>'
XL = '<script src="https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js"></script>'
pages = {
    'index':    ('Nb.rim — مقعدي', SB),
    'admin':    ('Nb.rim — لوحة الوزارة', SB),
    'review':   ('Nb.rim — فريق الموافقة', SB),
    'muraqib':  ('Nb.rim — المراقب', SB),
}
for name, (title, libs) in pages.items():
    html = (tpl.replace('{{TITLE}}', title).replace('{{LIBS}}', libs)
               .replace('{{COMMON_CSS}}', rd('common.css')).replace('{{PAGE_CSS}}', rd(name + '.css'))
               .replace('{{COMMON_JS}}', rd('common.js')).replace('{{PAGE_JS}}', rd(name + '.js')))
    html = html.replace('__LOGO__', rd('logo.b64').strip())
    (out / f'{name}.html').write_text(html, encoding='utf-8')
    print('built', name, len(html))
