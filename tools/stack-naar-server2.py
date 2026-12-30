#!/usr/bin/env python3
"""Zet een stack van media4 op server2, via de Portainer-API.

Gebruik (op MacBert, vanuit de repo):
  python3 tools/stack-naar-server2.py <stacknaam> [<stacknaam> ...]

Per stack:
  1. env ophalen uit de media4-stack (endpoint 2), DOCKER_DIR -> /volume1/docker, media4-IP's -> server2
  2. stack aanmaken op server2 (endpoint 3) vanuit branch migratie-ddclient-env; bestaat hij al, dan overslaan
  3. containers van die stack expliciet starten (stack aanmaken start ze niet)
  4. status tonen. Media4-containers blijven ongemoeid.
"""
import json, os, re, ssl, sys, time, urllib.request, urllib.error

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SEC = open(os.path.join(REPO, "secrets.env")).read()
def tok(n): return re.search(rf"^{n}=(.*)$", SEC, re.M).group(1).strip()
T4, T2, GT = tok("PORTAINER_TOKEN_MEDIA4"), tok("PORTAINER_TOKEN_SERVER2"), tok("GIT_TOKEN")
M4, S2 = "http://media4.local:9000", "https://192.168.1.77:9443"
BRANCH = "migratie-ddclient-env"
CTX = ssl.create_default_context(cafile=os.path.expanduser("~/portainer-server2.pem"))

def api(base, tok_, method, path, body=None):
    r = urllib.request.Request(base + path, method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"X-API-Key": tok_, "Content-Type": "application/json"})
    ctx = CTX if base == S2 else None
    try:
        with urllib.request.urlopen(r, context=ctx, timeout=300) as x:
            raw = x.read()
            return x.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()[:300]

def translate(v):
    v = v.replace("/volume2/@secrets", "/volume1/docker/secrets")
    return v.replace("192.168.1.66", "192.168.1.77").replace("media4.local", "192.168.1.77")

def stack_on(base, tok_, name, ep):
    for s in api(base, tok_, "GET", "/api/stacks")[1]:
        if s["Name"] == name and s["EndpointId"] == ep:
            return s
    return None

def main(names):
    for name in names:
        print(f"=== {name}")
        src = stack_on(M4, T4, name, 2)
        if not src:
            print("niet gevonden op media4, overgeslagen"); continue
        env = []
        for e in (api(M4, T4, "GET", f"/api/stacks/{src['Id']}")[1] or {}).get("Env") or []:
            v = e["value"]
            if e["name"] == "DOCKER_DIR": v = "/volume1/docker"
            env.append({"name": e["name"], "value": translate(v)})
        if stack_on(S2, T2, name, 3):
            print("bestaat al op server2, aanmaken overgeslagen")
        else:
            body = {"name": name, "repositoryURL": "https://github.com/bertdeelman/portainer-stacks",
                    "repositoryReferenceName": "refs/heads/" + BRANCH,
                    "composeFile": f"{name}/docker-compose.yml", "env": env,
                    "repositoryAuthentication": True, "repositoryUsername": "bertdeelman",
                    "repositoryPassword": GT}
            code, res = api(S2, T2, "POST", "/api/stacks/create/standalone/repository?endpointId=3", body)
            print("aanmaken HTTP", code, res if code >= 300 else "")
            if code >= 300: continue
        # containers van deze stack starten
        cts = api(S2, T2, "GET", "/api/endpoints/3/docker/containers/json?all=true")[1]
        for c in cts:
            if c.get("Labels", {}).get("com.docker.compose.project") != name: continue
            cn = c["Names"][0][1:]
            if c["State"] != "running":
                code, _ = api(S2, T2, "POST", f"/api/endpoints/3/docker/containers/{cn}/start")
                print("start", cn, code)
        time.sleep(15)
        cts = api(S2, T2, "GET", "/api/endpoints/3/docker/containers/json?all=true")[1]
        for c in cts:
            if c.get("Labels", {}).get("com.docker.compose.project") == name:
                print("STATUS", c["Names"][0][1:], c["State"], c["Status"])

if __name__ == "__main__":
    if len(sys.argv) < 2: sys.exit(__doc__)
    main(sys.argv[1:])
