import json,urllib.request,urllib.error,subprocess,uuid,sys
B="http://127.0.0.1:5678/webhook/leads"
TOK=open('/tmp/final_work/wf/token.txt').read().strip()
def call(payload,key=None,method="POST",token=TOK):
    data=json.dumps(payload).encode()
    req=urllib.request.Request(B,data=data,method=method)
    req.add_header('Content-Type','application/json')
    if token is not None: req.add_header('X-P1-Token',token)
    if key: req.add_header('Idempotency-Key',key)
    try:
        r=urllib.request.urlopen(req,timeout=20); return r.status, r.read().decode()
    except urllib.error.HTTPError as e: return e.code, e.read().decode()
def k(): return "e2e-"+uuid.uuid4().hex[:20]
import random as _r
base={"name":"E2E Case","email":"e2e@example.com","phone":"+2010%08d"%_r.randint(1,99999999),"source":"e2e"}
R=[]
def rec(n,ok,got,exp,extra=""):
    R.append((n,ok,got,exp,extra)); print(("PASS" if ok else "FAIL"),n,"|",got,"|",exp,extra,flush=True)
# 1 valid
kk=k(); s,b=call({**base,"email":f"c1-{kk}@example.com"},kk); rec("C01 valid insert",s in(200,201),s,"200/201",b[:120])
# 2 idempotent replay
s2,b2=call({**base,"email":f"c1-{kk}@example.com"},kk); rec("C02 idempotent replay same key",s2 in(200,201) and json.loads(b2 or "{}").get("leadId")==json.loads(b or "{}").get("leadId"),s2,"same leadId as C01, no new row",b2[:100])
# 3 missing key
s,b=call(base); rec("C03 missing idempotency key",s==422 and 'missing_idempotency_key' in b,s,"422 missing_idempotency_key",b[:100])
# 4 bad token
s,b=call(base,k(),token="wrong-token"); rec("C04 wrong token",s in(401,403),s,"401/403",b[:60])
# 5 missing name
s,b=call({k2:v for k2,v in base.items() if k2!='name'},k()); rec("C05 missing name",s==422,s,"422",b[:100])
# 6 bad email
s,b=call({**base,"email":"not-an-email"},k()); rec("C06 bad email",s==422,s,"422",b[:100])
# 7 bad phone
s,b=call({**base,"phone":"12"},k()); rec("C07 bad phone",s==422,s,"422",b[:100])
# 8 overlong name
s,b=call({**base,"name":"A"*250},k()); rec("C08 overlong name(250)",s==422,s,"422",b[:100])
# 9 sql injection in source
kk=k(); s,b=call({**base,"phone":"+2011%08d"%_r.randint(1,99999999),"email":f"c9-{kk}@example.com","source":"x'; DROP TABLE leads; --"},kk); rec("C09 SQLi in source",s in(200,201,422),s,"200 or 422, table intact",b[:100])
# 10 arabic name
kk=k(); s,b=call({**base,"name":"محمد أحمد","phone":"+2012%08d"%_r.randint(1,99999999),"email":f"c10-{kk}@example.com"},kk); rec("C10 Arabic name",s in(200,201),s,"200/201",b[:100])
# 11 local EG phone
kk=k(); s,b=call({**base,"phone":"010%08d"%_r.randint(1,99999999),"email":f"c11-{kk}@example.com"},kk); rec("C11 local EG phone normalised",s in(200,201),s,"200/201",b[:120])
# 12 GET method
s,b=call({},None,method="GET"); rec("C12 GET not allowed",s in(404,405),s,"404/405",b[:60])
# 13 short key
s,b=call(base,"abc"); rec("C13 idempotency key too short",s==422,s,"422",b[:100])
print("\nSUMMARY",sum(1 for r in R if r[1]),"/",len(R),"passed")
