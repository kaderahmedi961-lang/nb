#!/usr/bin/env python3
"""يقرأ .env ويكتب رابط Supabase والمفتاح العام داخل ملفات HTML الأربعة."""
import pathlib, re, sys
root = pathlib.Path(__file__).parent
env = {}
f = root / '.env'
if not f.exists(): sys.exit('لا يوجد ملف .env — انسخ .env.example إلى .env أولاً')
for line in f.read_text(encoding='utf-8').splitlines():
    line = line.strip()
    if line and not line.startswith('#') and '=' in line:
        k, v = line.split('=', 1); env[k.strip()] = v.strip().strip('"\'')
url, key = env.get('SUPABASE_URL', ''), env.get('SUPABASE_ANON_KEY', '')
if not url or not key: sys.exit('SUPABASE_URL و SUPABASE_ANON_KEY مطلوبان في .env')
targets = [root / f'{n}.html' for n in ('index', 'admin', 'review', 'muraqib')] + [root / 'src' / 'common.js']
for p in targets:
    if not p.exists(): continue
    s = p.read_text(encoding='utf-8')
    s = re.sub(r'const SUPABASE_URL = ".*?";', lambda m: f'const SUPABASE_URL = "{url}";', s)
    s = re.sub(r'const SUPABASE_ANON_KEY = ".*?";', lambda m: f'const SUPABASE_ANON_KEY = "{key}";', s)
    p.write_text(s, encoding='utf-8'); print('updated', p.name)
