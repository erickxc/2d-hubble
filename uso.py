"""Regra genérica de uso: o log de acesso do site do produto vira volume, erros e lentidão no host do produto.

Serve para qualquer produto com site atrás de nginx, gunicorn ou uvicorn (hoje Pregão e Harmonização), sem mudar nada
no produto. Por rodada, no host do produto ('host' na config do coletor):
  - uso.visitas: visitas novas (mesmo IP real sem 30 min de pausa, padrão de mercado; lembrado entre rodadas);
  - uso.requisicoes e uso.erros (respostas 5xx), inclusive 0;
  - uso.tela["<rota>"]: requisições por rota (sem query string, números e ids viram :id; no máximo MAX_TELAS rotas,
    lembradas entre rodadas, o resto em "Outras");
  - uso.tempo (média em s) e uso.nota (APDEX, T = 1 s, 5xx vale 0), só quando a linha traz o tempo de resposta
    (nginx com $request_time no fim, "rt=0.123" ou "request_time=0.123").
Fica de fora: user agent Zabbix, checagens de saúde e arquivos estáticos. Linha que não é de acesso é ignorada.
O motor (coletor.py) injeta zabbix, pasta e produto (o host vem de PRODUTOS[produto]); com 'site' na config ele
já passa só as linhas desse container. Estado separado por produto.
A leitura do docker, o estado, o envio e a trava ficam no motor.
"""
from __future__ import annotations

import json
import os
import re

zabbix = None   # o motor (coletor.py) injeta a chamada à API,
pasta = "."     # a pasta de estado (visitas e telas entre rodadas)
produto = None  # e o nome do produto em coletor.PRODUTOS ('pregao', 'harmonizacao')

T = 1.0                       # APDEX: até 1 s satisfeito, até 4 s tolerado, acima frustrado
SESSAO_MS = 30 * 60 * 1000    # visita: mesmo IP sem 30 min de pausa
MAX_TELAS = 15

# nginx/gunicorn (combined): ip - user [data] "MÉTODO caminho HTTP/x" status bytes "referer" "agente"
# [+ "X-Forwarded-For" do nginx da 187] [+ tempo de resposta]
COMBINED = re.compile(r'^(\S+) \S+ \S+ \[[^\]]+\] "\S+ (\S+) HTTP/[\d.]+" (\d{3}) \S+ "[^"]*" "([^"]*)"'
                      r'(?: "([^"]*)")?(?:\s+(?:rt=|request_time=)?(\d+(?:\.\d+)?))?')
UVICORN = re.compile(r'^INFO:\s+(\S+):\d+ - "\S+ (\S+) HTTP/[\d.]+" (\d{3})')
SAUDE = re.compile(r"^/(api/)?(health|saude)(/|$)")
ESTATICO = re.compile(r"(^/assets/|favicon|\.(js|mjs|css|map|png|jpe?g|gif|webp|svg|ico|woff2?|ttf)$)", re.I)
ID = re.compile(r"^(\d+|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{16,}|(?=[A-Za-z0-9_-]*\d)[A-Za-z0-9_-]{20,})$", re.I)


def rota_de(caminho: str) -> str:
    """Caminho -> rota: sem query string, números e ids viram :id."""
    caminho = caminho.split("?")[0].split("#")[0] or "/"
    partes = [":id" if ID.match(p) else p for p in caminho.split("/")]
    return re.sub(r'["\\]', "", "/".join(partes))[:100] or "/"


def ler(msg: str):
    """Linha de acesso -> (ip, rota, status, segundos ou None); None se não é acesso ou fica de fora."""
    m = COMBINED.match(msg)
    if m:
        ip, caminho, status, agente, xff, tempo = m.groups()
        # Sondas e checagens automáticas não são uso: a sonda do Zabbix e o healthcheck por curl/wget (a Harmonização
        # tinha ~2 por minuto de "curl/8.x" em 127.0.0.1, que inflavam requisições e visitas)
        if "Zabbix" in agente or agente.lower().startswith(("curl/", "wget/")):
            return None
        if xff and xff != "-":
            ip = xff.split(",")[0].strip()
    else:
        m = UVICORN.match(msg)
        if not m:
            return None
        ip, caminho, status = m.groups()
        tempo = None
    caminho = caminho.split("?")[0]
    if SAUDE.match(caminho) or ESTATICO.search(caminho):
        return None
    return ip, rota_de(caminho), int(status), float(tempo) if tempo else None


def espec_de(k: str):
    m = re.search(r'\["(.+)"\]$', k)
    regras = [
        (r"^uso\.visitas$", {"name": "Uso · visitas (por rodada)", "value_type": 3}),
        (r"^uso\.requisicoes$", {"name": "Uso · requisições (por rodada)", "value_type": 3}),
        (r"^uso\.erros$", {"name": "Uso · erros do servidor, 5xx (por rodada)", "value_type": 3}),
        (r"^uso\.tela\[", {"name": f"Uso · acessos · {m.group(1) if m else ''}", "value_type": 3}),
        (r"^uso\.tempo$", {"name": "Uso · tempo de resposta (média)", "value_type": 0, "units": "!s"}),
        (r"^uso\.nota$", {"name": "Uso · APDEX (T = 1 s)", "value_type": 0}),
    ]
    for padrao, e in regras:
        if re.search(padrao, k):
            return dict(e)
    return None


def garantir_itens(pares: set[tuple[str, str]]) -> dict:
    """Cria os itens que faltam no host do produto (que já existe: o motor avisa se não) -> {(host, chave): itemid}."""
    ids = {}
    por_host: dict[str, set] = {}
    for h, k in pares:
        por_host.setdefault(h, set()).add(k)
    for nome_host, chaves in por_host.items():
        hs = zabbix("host.get", {"filter": {"host": nome_host}, "output": ["hostid"]})
        if not hs:
            continue
        hostid, todas = hs[0]["hostid"], sorted(chaves)
        existentes = {i["key_"]: i["itemid"] for i in zabbix("item.get", {"hostids": hostid, "filter": {"key_": todas}, "output": ["itemid", "key_"]})}
        novos = [{**espec_de(k), "key_": k, "type": 2, "hostid": hostid} for k in todas if k not in existentes and espec_de(k)]
        if novos:
            for i in range(0, len(novos), 40):
                zabbix("item.create", novos[i:i + 40])
            print(f"itens criados em {nome_host}: {len(novos)}")
            existentes = {i["key_"]: i["itemid"] for i in zabbix("item.get", {"hostids": hostid, "filter": {"key_": todas}, "output": ["itemid", "key_"]})}
        for k, v in existentes.items():
            ids[(nome_host, k)] = v
    return ids


def processar(linhas, agora_ms: int):
    """Linhas novas (motor: carimbo, clock, ns, mensagem, nível) -> eventos (host, chave, valor, ms), um por item e
    rodada, no horário da rodada."""
    from coletor import PRODUTOS
    if produto not in PRODUTOS:
        raise RuntimeError(f"uso: produto desconhecido: {produto!r}")
    host = PRODUTOS[produto]["host"]
    arq = os.path.join(pasta, f"uso-{produto}.json")
    try:
        with open(arq, encoding="utf-8") as f:
            est = json.load(f)
    except (OSError, ValueError):
        est = {}
    vistos, telas = est.get("ips", {}), est.get("telas", [])
    visitas = requisicoes = erros = 0
    por_tela: dict[str, int] = {}
    tempos, notas = [], []
    for _, clock, ns, msg, _ in linhas:
        a = ler(msg)
        if not a:
            continue
        ip, rota, status, s = a
        ms = clock * 1000 + ns // 1000000
        requisicoes += 1
        erros += status >= 500
        if ip not in vistos or ms - vistos[ip] > SESSAO_MS:
            visitas += 1
        vistos[ip] = max(ms, vistos.get(ip, 0))
        if rota not in telas and len(telas) < MAX_TELAS:
            telas.append(rota)
        tela = rota if rota in telas else "Outras"
        por_tela[tela] = por_tela.get(tela, 0) + 1
        if s is not None:
            tempos.append(s)
            notas.append(0 if status >= 500 else 1 if s <= T else 0.5 if s <= 4 * T else 0)
    eventos = [(host, "uso.visitas", visitas, agora_ms), (host, "uso.requisicoes", requisicoes, agora_ms),
               (host, "uso.erros", erros, agora_ms)]
    eventos += [(host, f'uso.tela["{t}"]', n, agora_ms) for t, n in sorted(por_tela.items())]
    if tempos:
        eventos += [(host, "uso.tempo", round(sum(tempos) / len(tempos), 3), agora_ms),
                    (host, "uso.nota", round(sum(notas) / len(notas), 3), agora_ms)]
    limite = max((c * 1000 for _, c, _, _, _ in linhas), default=agora_ms) - SESSAO_MS
    try:
        tmp = arq + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"ips": {k: v for k, v in vistos.items() if v > limite}, "telas": telas}, f, ensure_ascii=False)
        os.replace(tmp, arq)
    except OSError as e:
        print(f"uso: não gravou {arq}: {e}")
    return eventos, f"uso: {requisicoes} requisições, {visitas} visitas, {erros} erros"


def teste():
    import tempfile
    global pasta, produto
    pasta, produto = tempfile.mkdtemp(), "pregao"
    l = lambda clock, msg: ("", clock, 0, msg, "info")
    ua = '"https://pregao.plataforma2d.com.br/" "Mozilla/5.0 (Windows NT 10.0; Win64; x64)"'
    t0 = 1796212313   # 02/12/2026 11:51:53 UTC
    rodada1 = [
        l(t0, f'172.16.1.1 - - [02/Dec/2026:11:51:53 +0000] "GET /api/dashboard-data?year=2026&month=Dezembro&segment=Todos HTTP/1.1" 200 51234 {ua} "189.6.10.20"'),
        l(t0, f'172.16.1.1 - - [02/Dec/2026:11:51:53 +0000] "GET /assets/2D-horizontal-destaque-CzGgOFOA.png HTTP/1.1" 200 74539 {ua} "189.6.10.20"'),
        l(t0 + 3, f'172.16.1.1 - - [02/Dec/2026:11:51:56 +0000] "GET /api/events HTTP/1.1" 200 0 {ua} "189.6.10.20"'),
        l(t0 + 134, '172.16.1.1 - - [02/Dec/2026:11:54:07 +0000] "GET / HTTP/1.1" 200 864 "-" "Zabbix" "172.16.7.4"'),
        l(t0 + 135, f'172.16.1.1 - - [02/Dec/2026:11:54:08 +0000] "GET /api/health HTTP/1.1" 200 2 {ua} "189.6.10.20"'),
        l(t0 + 136, 'INFO:     10.0.0.5:4410 - "POST /api/x HTTP/1.1" 503 Service Unavailable'),
        l(t0 + 137, 'INFO:     10.0.0.5:4410 - "GET /health HTTP/1.1" 200 OK'),
        l(t0 + 138, 'pregao-watcher: sincronizado em 3s'),
    ]
    ev = lambda r: {k: v for _, k, v, _ in r[0]}
    r1 = processar(rodada1, (t0 + 140) * 1000)
    assert {h for h, _, _, _ in r1[0]} == {"2d-pregao"}, r1
    r1 = ev(r1)
    assert r1 == {"uso.visitas": 2, "uso.requisicoes": 3, "uso.erros": 1, 'uso.tela["/api/dashboard-data"]': 1,
                  'uso.tela["/api/events"]': 1, 'uso.tela["/api/x"]': 1}, r1
    # mesmo IP 10 min depois: mesma visita; 40 min sem aparecer: visita nova. Tempo do nginx e gunicorn padrão
    rodada2 = [
        l(t0 + 600, f'172.16.1.1 - - [02/Dec/2026:12:01:53 +0000] "GET /api/pedidos/123?x=1 HTTP/1.1" 200 10 {ua} "189.6.10.20, 172.16.1.9" 0.500'),
        l(t0 + 601, f'10.0.0.9 - - [02/Dec/2026:12:01:54 +0000] "GET /api/lojas/550e8400-e29b-41d4-a716-446655440000/itens HTTP/1.1" 500 10 {ua} "-" rt=2.0'),
        l(t0 + 136 + 2400, 'INFO:     10.0.0.5:4411 - "GET /api/x HTTP/1.1" 200 OK'),
        l(t0 + 2600, f'10.0.0.7 - - [02/Dec/2026:12:35:13 +0000] "GET /app/favicon.ico HTTP/1.1" 200 10 "-" "Mozilla/5.0"'),
        l(t0 + 2601, f'10.0.0.7 - - [02/Dec/2026:12:35:14 +0000] "GET /relatorio HTTP/1.1" 200 10 "-" "Mozilla/5.0"'),
    ]
    r2 = ev(processar(rodada2, (t0 + 2700) * 1000))
    assert r2["uso.visitas"] == 3 and r2["uso.requisicoes"] == 4 and r2["uso.erros"] == 1, r2   # 10.0.0.9, .5 de novo, .7
    assert r2['uso.tela["/api/pedidos/:id"]'] == 1 and r2['uso.tela["/api/lojas/:id/itens"]'] == 1, r2
    assert r2["uso.tempo"] == 1.25 and r2["uso.nota"] == 0.5, r2   # 0,5 s satisfeito; 2 s com 500 vale 0
    # no máximo MAX_TELAS rotas, lembradas entre rodadas; o resto em "Outras"
    r3 = ev(processar([l(t0 + 2800 + i, f'INFO:     10.0.0.5:1 - "GET /tela{chr(97 + i)} HTTP/1.1" 200 OK') for i in range(12)],
                      (t0 + 2900) * 1000))
    telas = [k for k in r3 if k.startswith("uso.tela[")]
    assert len(telas) == 10 and r3['uso.tela["Outras"]'] == 3 and r3["uso.visitas"] == 0, r3   # 6 lembradas + 9 novas
    assert sum(r3[k] for k in telas) == r3["uso.requisicoes"] == 12
    assert ev(processar([], (t0 + 4500) * 1000)) == {"uso.visitas": 0, "uso.requisicoes": 0, "uso.erros": 0}
    with open(os.path.join(pasta, "uso-pregao.json"), encoding="utf-8") as f:
        assert set(json.load(f)["ips"]) == {"10.0.0.5"}   # IPs sem aparecer há 30 min são esquecidos
    # outro produto: host dele e estado separado (10.0.0.5 é visita nova na Harmonização)
    produto = "harmonizacao"
    r5 = processar([l(t0 + 4500, 'INFO:     10.0.0.5:1 - "GET /a HTTP/1.1" 200 OK')], (t0 + 4600) * 1000)
    assert {h for h, _, _, _ in r5[0]} == {"2d-harmonizacao"} and ev(r5)["uso.visitas"] == 1, r5
    assert os.path.exists(os.path.join(pasta, "uso-harmonizacao.json"))
    produto = None
    try:
        processar([], 0)
        assert False, "sem produto deveria falhar"
    except RuntimeError:
        pass
