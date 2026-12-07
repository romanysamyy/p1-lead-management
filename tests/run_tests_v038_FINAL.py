#!/usr/bin/env python3
"""v0.3.8 regression: the SAME 49 cases as run_tests_v03.py, with run-scoped identifiers.
Why: the original suite uses fixed identifiers (lead01@example.com, 010 1234 5678, ...) that the earlier runs already
wrote into p1leads. Deletion is forbidden (Romany's standing rule), so a literal re-run would return 409 for cases that
must be 201 and would prove nothing about the migration. Every case, expectation and duplicate relationship is kept;
only the identifier VALUES are derived per run: emails get a +<tag> suffix in the local part, and valid phone numbers
are re-mapped inside the same country code and length so each case keeps its format class.
Invalid inputs (bad email, bad phone, unknown country code, too short/long) are left exactly as they were, so their
422 expectations still test the same rejection paths. usage: run_tests_v038.py <webhook path> <tag>"""
import json, os, sys, time, uuid, re, hashlib, urllib.request
PATH_, TAG = sys.argv[1], sys.argv[2]
ROOT = '/tmp/final_work'
BASE = 'http://localhost:5678/webhook/'

def post(body, path='leads'):
    _h = {'Content-Type': 'application/json', 'Idempotency-Key': uuid.uuid4().hex}
    if os.environ.get('P1_TOKEN'):
        _h['X-P1-Token'] = os.environ['P1_TOKEN']
    r = urllib.request.Request(BASE + path, method='POST', data=json.dumps(body).encode(), headers=_h)
    t = time.time()
    try:
        resp = urllib.request.urlopen(r); code = resp.status; txt = resp.read().decode()
    except urllib.error.HTTPError as e:
        code = e.code; txt = e.read().decode()
    try:
        b = json.loads(txt)
    except Exception:
        b = txt
    return code, b, round((time.time() - t) * 1000)

def temail(e):
    if not e:
        return e
    i = e.rfind('@')
    if i < 0:
        return e + '+' + TAG          # still invalid on purpose
    return e[:i] + '+' + TAG + e[i:]

def norm_phone(s):
    d = re.sub(r'[^\d+]', '', s)
    if d.startswith('00'):
        return '+' + d[2:]
    if d.startswith('+'):
        return d
    if d.startswith('0'):
        return '+20' + d[1:]
    return d

def _digits(seed, n):
    h = hashlib.sha256((TAG + '|' + seed).encode()).hexdigest()
    return str(int(h, 16)).zfill(40)[:n]

def _pick(seed, chars):
    h = hashlib.sha256((TAG + '|' + seed).encode()).hexdigest()
    return chars[int(h, 16) % len(chars)]

def tphone(p):
    n = norm_phone(p)
    m = re.fullmatch(r'\+201([0125])(\d{8})', n)
    if m:
        return '+201' + m.group(1) + _digits(n, 8)
    m = re.fullmatch(r'\+4420(\d{8})', n)
    if m:
        return '+4420' + _pick(n, '378') + _digits(n, 7)
    m = re.fullmatch(r'\+1202(\d{7})', n)
    if m:
        return '+1202' + _pick(n, '23456789') + _digits(n, 6)
    m = re.fullmatch(r'\+9665(\d{8})', n)
    if m:
        return '+9665' + _pick(n, '35') + _digits(n, 7)
    return p

def tbody(b):
    out = dict(b)
    if 'email' in out:
        out['email'] = temail(out['email'])
    if 'phone' in out:
        out['phone'] = tphone(out['phone'])
    return out

def texp(e):
    if not e:
        return e
    out = dict(e)
    if 'email' in out:
        out['email'] = temail(out['email'])
    if 'phone' in out:
        out['phone'] = tphone(out['phone'])
    return out

core = [
('TC01','Valid new lead, messy email and phone',{'name':'Mona Adel','email':'Mona.Adel@Example.com ','phone':'010 1234 5678'},201,{'result':'saved','email':'mona.adel@example.com','phone':'+201012345678'}),
('TC02','Duplicate by email (different phone)',{'name':'Mona A','email':'mona.adel@example.com','phone':'01199998888'},409,{'result':'duplicate','duplicateBy':'email'}),
('TC03','Duplicate by phone (different email, +20 format)',{'name':'Karim','email':'karim@example.com','phone':'+201012345678'},409,{'result':'duplicate','duplicateBy':'phone'}),
('TC04','Missing name',{'name':'','email':'x1@example.com','phone':'01055556666'},422,{'result':'rejected','errors':['missing_name']}),
('TC05','Invalid email',{'name':'Sara','email':'sara@@example','phone':'01055556666'},422,{'result':'rejected','errors':['invalid_email']}),
('TC06','International phone (UK, 00 prefix)',{'name':'John Doe','email':'john@example.org','phone':'0044 20 7946 0958'},201,{'result':'saved','phone':'+442079460958'}),
('TC07','Invalid phone',{'name':'Omar','email':'omar@example.com','phone':'123'},422,{'result':'rejected','errors':['invalid_phone']}),
('TC08','Empty payload',{},422,{'result':'rejected','errors':['missing_name','invalid_email','invalid_phone']}),
('TC09','Same exact payload re-sent (duplicate webhook delivery)',{'name':'John Doe','email':'john@example.org','phone':'0044 20 7946 0958'},409,{'result':'duplicate','duplicateBy':'email'}),
]
ds = []
for i in range(1, 19): ds.append((f'Test Lead {i:02d}', f'lead{i:02d}@example.com', f'0100100{i:04d}', 201, 'valid new'))
for i in range(1, 5): ds.append((f'Test Lead {i:02d} again', f' LEAD{i:02d}@Example.com ', f'0110200{i:04d}', 409, 'duplicate email (case/space)'))
for i in range(5, 8): ds.append((f'Test Lead {i:02d} phone', f'phonedup{i:02d}@example.com', f'+20 100 100 {i:04d}'.replace('+20 100 100', '+20 1001 00'), 409, 'duplicate phone (formatted)'))
for i in range(1, 3): ds.append((f'Bad Email {i}', f'not-an-email-{i}', '01201000000', 422, 'invalid email'))
for i in range(1, 3): ds.append(('', f'noname{i}@example.com', f'0120100{i:04d}', 422, 'missing name'))
ds.append(('Bad Phone', 'badphone@example.com', '12-34', 422, 'invalid phone'))
assert len(ds) == 30
for k, (nm, em, ph, code, why) in enumerate(ds, 1):
    core.append((f'DS{k:02d}', f'Dataset lead {k}: {why}', {'name': nm, 'email': em, 'phone': ph}, code, {}))
PV = [('PV01','Egypt mobile 010 national format','01002223301',201),('PV02','Egypt mobile +20 spaced','+20 100 222 3302',201),
      ('PV03','UK fixed line, 00 prefix (different number from TC06)','0044 20 7946 0123',201),
      ('PV04','US number +1','+1 202 555 0143',201),('PV05','Saudi mobile','+966 50 123 4567',201),
      ('PV06','Too short','+20 100 000',422),('PV07','Letters','phone-number',422),
      ('PV08','Unknown country code +999','+999 123456789',422),('PV09','Too long','+20 100 222 3303 99999',422),
      ('PV10','Egypt landline-like prefix not mobile, wrong length','0212345',422)]
for k, (cid, t, ph, code) in enumerate(PV, 1):
    core.append((cid, 'Phone validation: ' + t, {'name': 'Phone Probe ' + cid, 'email': cid.lower() + '@example.com', 'phone': ph}, code, {}))
core.append(('TC10','Injected failure (test-only flag simulate_failure) to trigger the Error Handler workflow',
             {'name':'Boom','email':'boom@example.com','phone':'01012340000','simulate_failure':True},500,None))

res = []
for cid, title, body, ecode, ebody in core:
    if cid == 'TC10':
        continue
    b_in, b_exp = tbody(body), texp(ebody)
    code, b, ms = post(b_in, PATH_)
    ok = code == ecode and (b_exp is None or all(b.get(k) == v for k, v in b_exp.items()))
    res.append({'id': cid, 'title': title, 'input': b_in, 'expected_status': ecode, 'expected_body_contains': b_exp,
                'actual_status': code, 'actual_body': b, 'ms': ms, 'pass': ok})
    print(cid, code, 'PASS' if ok else 'FAIL', b if not ok else '')
    time.sleep(0.3)

json.dump(res, open(os.path.join(ROOT, 'test', 'results', 'results_v0.3_' + TAG + '_n8n-2.50.7.json'), 'w', encoding='utf-8'), indent=1, ensure_ascii=False)
p = sum(r['pass'] for r in res)
with open(os.path.join(ROOT, 'test', 'results', 'test-report_v0.3_' + TAG + '.md'), 'w', encoding='utf-8') as f:
    f.write(f"# Project 1 regression [{TAG}, webhook /{PATH_}] (n8n 2.50.7 ONLY, mock data, local webhook)\n\n"
            f"Run: {time.strftime('%Y-%m-%d %H:%M')} Cairo. Passed {p}/{len(res)}. Not attributed to 3.4.4. "
            f"Same 49 cases as run_tests_v03.py; identifiers are run-scoped (tag `{TAG}`) because the fixed ones from the "
            f"earlier runs already exist in the migrated database and deletion is forbidden.\n\n"
            "| ID | Case | Input | Expected | Actual | Result |\n|---|---|---|---|---|---|\n")
    for r in res:
        f.write(f"| {r['id']} | {r['title']} | `{json.dumps(r['input'],ensure_ascii=False)}` | {r['expected_status']} "
                f"{json.dumps(r['expected_body_contains'],ensure_ascii=False) if r['expected_body_contains'] else ''} | "
                f"{r['actual_status']} `{json.dumps(r['actual_body'],ensure_ascii=False)}` | {'PASS' if r['pass'] else 'FAIL'} |\n")
print(f'{p}/{len(res)} passed')
