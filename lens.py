"""Regra das métricas do Lens: linhas [metrica] e [uso] do container 2d-lens viram medições no Zabbix.

Copiada sem mudança de regra do coletor-logs-docker.py (repositório do Lens): APDEX por requisição, tempo por rota,
módulo, etapa, objetivo e premissa, tempo de tela, filtro e detalhe, acessos, cliques, último acesso, visitas, data e
atraso da base. Itens e hosts dos clientes são criados na primeira vez (garantir_itens). A leitura do docker, o estado,
o envio e a trava ficam no motor (coletor.py).
"""
from __future__ import annotations

import datetime as dt
import json
import re
import subprocess

HOST_LENS = "2d-lens"
CONTAINER = "2d-lens"
zabbix = None   # o motor (coletor.py) injeta a chamada à API


def registrar(texto: str) -> None:
    print(texto)

CLIENTES = {"quality": "Quality"}
OBJETIVOS = {"proteger": "Proteger", "equilibrar": "Equilibrar", "competir": "Competir"}
CALCULOS = {"leitura_base": "Leitura da base", "margem": "Margem e métricas", "curva": "Curva da Price",
            "tendencias": "Tendências", "giro": "Giro", "nao_harmonizados": "Não harmonizados"}
for _o, _n in OBJETIVOS.items():
    CALCULOS[f"premissas_{_o}"] = f"Premissas · {_n}"
    CALCULOS[f"price_{_o}"] = f"Conferência Price · {_n}"
PREMISSAS = {"dreno": "Dreno de margem", "volume": "Volume mal remunerado", "erosao": "Margem em erosão",
             "devolucao": "Devolução", "competir": "Espaço para competir", "demanda": "Demanda perdendo força",
             "capturar": "Capturar margem", "equilibrio": "Em equilíbrio"}
# rota-modelo -> (módulo, T do APDEX); módulo None = fora do APDEX
MODULOS = [
    (r"^/api/health$", None, 0), (r"/recarregar$", None, 0), (r"\(sem rota\)$", None, 0), (r"/telemetria$", None, 0),
    (r"^/api/auth/", "Login", 1), (r"/:empresa/(resumo|contagens)$|^/api/empresas$", "Cabeçalho e filtros", 0.5),
    (r"/:empresa/sugestoes$", "Busca", 0.3), (r"/:empresa/historia$", "Visão geral", 1),
    (r"/:empresa/skus/:sku$", "Detalhe do produto", 1), (r"/:empresa/skus$", "SKUs", 1),
    (r"/:empresa/(produtos|nao-harmonizados)$", "Produtos", 1), (r"/:empresa/marcas", "Fabricantes", 1),
    (r"/:empresa/(acompanhamento|favoritos|listas/:lista)$", "Acompanhamento", 1), (r"/:empresa/config$", "Configuração", 0.5),
]



def host_do_cliente(em: str) -> str:
    return CLIENTES.get(em, em[:1].upper() + em[1:])


def modulo_de(rota: str):
    for padrao, nome, alvo in MODULOS:
        if re.search(padrao, rota):
            return nome, alvo
    return "Outros", 1


def atraso_dias_uteis(fim: str) -> int:
    """Dias úteis (segunda a sábado) entre a última venda e a esperada (ontem; na segunda, sábado)."""
    hoje = dt.date.today()
    esperado = hoje - dt.timedelta(days=2 if hoje.weekday() == 0 else 1)
    dia = dt.date.fromisoformat(fim) + dt.timedelta(days=1)
    n = 0
    while dia <= esperado:
        if dia.weekday() != 6:
            n += 1
        dia += dt.timedelta(days=1)
    return n


def espec_de(k: str):
    m = re.search(r'\["(.+)"\]$', k)
    a = m.group(1) if m else ""
    regras = [
        (r"^lens\.nota$", {"name": "APDEX dos usuários (nota por requisição)", "value_type": 0}),
        (r"^lens\.modulo\.nota\[", {"name": f"APDEX · {a}", "value_type": 0}),
        (r"^lens\.modulo\.tempo\[", {"name": f"API · {a}", "value_type": 0, "units": "!s"}),
        (r"^lens\.rota\.tempo\[", {"name": f"Rota · {a}", "value_type": 0, "units": "!s"}),
        (r"^lens\.rota\.itens\[", {"name": f"Itens · {a}", "value_type": 3}),
        (r"^lens\.fria\.tempo$", {"name": "1ª resposta após pausa", "value_type": 0, "units": "!s"}),
        (r"^lens\.etapa\.tempo\[", {"name": f"Cálculo · {CALCULOS.get(a, a)}", "value_type": 0, "units": "!s"}),
        (r"^lens\.objetivo\.tempo\[", {"name": f"Objetivo · {OBJETIVOS.get(a, a)}", "value_type": 0, "units": "!s"}),
        (r"^lens\.premissa\.tempo\[", {"name": f"Premissa · {PREMISSAS.get(a, a)}", "value_type": 0, "units": "!s"}),
        (r"^lens\.tela\.tempo\[", {"name": f"Tela · {a}", "value_type": 0, "units": "!s"}),
        (r"^lens\.filtro\.tempo\[", {"name": f"Filtro · {a}", "value_type": 0, "units": "!s"}),
        (r"^lens\.jornada\.tempo\[", {"name": f"Jornada · {a}", "value_type": 0, "units": "!s"}),
        (r"^lens\.acesso\[", {"name": f"Acessos · {a}", "value_type": 3}),
        (r"^lens\.clique\[", {"name": f"Cliques · {a}", "value_type": 3}),
        (r"^lens\.visita$", {"name": "Visitas (aberturas do Lens)", "value_type": 3}),
        (r"^lens\.ultimo\[", {"name": f"Último acesso · {a}", "value_type": 3, "units": "unixtime"}),
        (r"^lens\.dados\.fim$", {"name": "Dados até", "value_type": 3, "units": "unixtime"}),
        (r"^lens\.dados\.atraso$", {"name": "Atraso dos dados", "value_type": 3, "units": "dias"}),
    ]
    for padrao, e in regras:
        if re.search(padrao, k):
            return dict(e)
    return None


def calculado_de(k: str):
    if k == "lens.visita":
        return {"key_": "lens.visita.media30d", "name": "Visitas por dia (30 dias)", "value_type": 0, "delay": "1h",
                "params": "sum(//lens.visita,30d)/30"}
    m = re.match(r'^lens\.ultimo\["(.+)"\]$', k)
    if m:
        return {"key_": f'lens.ultimo.ha["{m.group(1)}"]', "name": f"Último acesso · {m.group(1)} (há)", "value_type": 3,
                "units": "s", "delay": "1m", "params": f"now()-last(//{k})"}
    return None


def garantir_itens(pares: set[tuple[str, str]]) -> dict:
    ids = {}
    por_host: dict[str, set] = {}
    for h, k in pares:
        por_host.setdefault(h, set()).add(k)
    for nome_host, chaves in por_host.items():
        hs = zabbix("host.get", {"filter": {"host": nome_host}, "output": ["hostid"]})
        if hs:
            hostid = hs[0]["hostid"]
        else:
            g = zabbix("hostgroup.get", {"filter": {"name": "2D Lens · Clientes"}, "output": ["groupid"]})
            gid = g[0]["groupid"] if g else zabbix("hostgroup.create", {"name": "2D Lens · Clientes"})["groupids"][0]
            hostid = zabbix("host.create", {"host": nome_host, "name": nome_host, "groups": [{"groupid": gid}],
                                            "description": "Cliente do 2D Lens: dados de uso e desempenho (coletor-logs-docker.py)"})["hostids"][0]
            registrar(f"host criado: {nome_host}")
        calculados = {c["key_"]: c for c in (calculado_de(k) for k in chaves) if c}
        todas = sorted(chaves | set(calculados))
        existentes = {i["key_"]: i["itemid"] for i in zabbix("item.get", {"hostids": hostid, "filter": {"key_": todas}, "output": ["itemid", "key_"]})}
        novos = []
        for k in todas:
            if k in existentes:
                continue
            e = espec_de(k)
            if e:
                novos.append({**e, "key_": k, "type": 2, "hostid": hostid})
            if k in calculados:
                novos.append({**calculados[k], "type": 15, "hostid": hostid})
        if novos:
            for i in range(0, len(novos), 40):
                zabbix("item.create", novos[i:i + 40])
            registrar(f"itens criados em {nome_host}: {len(novos)}")
            existentes = {i["key_"]: i["itemid"] for i in zabbix("item.get", {"hostids": hostid, "filter": {"key_": todas}, "output": ["itemid", "key_"]})}
        for k, v in existentes.items():
            ids[(nome_host, k)] = v
    return ids


def medir(metricas: list, usos: list, ev) -> None:
    for m in metricas:
        s = (m.get("ms") or 0) / 1000.0
        t = m["t"]
        h = host_do_cliente(m["em"]) if m.get("em") else HOST_LENS
        rota = f"{m.get('m')} {m.get('r')}"
        ev(h, f'lens.rota.tempo["{rota}"]', s, t)
        if m.get("n") is not None:
            ev(h, f'lens.rota.itens["{rota}"]', m["n"], t)
        if m.get("f"):
            ev(h, "lens.fria.tempo", s, t)
        if m.get("o"):
            ev(h, f'lens.objetivo.tempo["{m["o"]}"]', s, t)
        if m.get("p"):
            ev(h, f'lens.premissa.tempo["{m["p"]}"]', s, t)
        for nome, ms in (m.get("e") or {}).items():
            ev(h, f'lens.etapa.tempo["{nome}"]', ms / 1000.0, t)
        if m.get("d") and m.get("em"):
            ev(h, "lens.dados.fim", int(dt.datetime.fromisoformat(m["d"]).timestamp()), t)
            ev(h, "lens.dados.atraso", atraso_dias_uteis(m["d"]), t)
        modulo, alvo = modulo_de(str(m.get("r") or ""))
        if modulo is None:
            continue
        nota = 0 if (m.get("s") or 0) >= 500 else 1 if s <= alvo else 0.5 if s <= 4 * alvo else 0
        ev(h, "lens.nota", nota, t)
        ev(h, f'lens.modulo.nota["{modulo}"]', nota, t)
        ev(h, f'lens.modulo.tempo["{modulo}"]', s, t)
    for u in usos:
        h = host_do_cliente(u["em"]) if u.get("em") else HOST_LENS
        t, e = u["t"], u["ev"]
        s = e["ms"] / 1000.0 if e.get("ms") is not None else None
        tipo, mod = e.get("t"), e.get("m")
        if tipo == "tela":
            if s is not None:
                ev(h, f'lens.tela.tempo["{mod}"]', s, t)
            if e.get("i"):
                ev(h, "lens.visita", 1, t)
        elif tipo == "filtro" and s is not None:
            ev(h, f'lens.filtro.tempo["{mod}"]', s, t)
        elif tipo == "detalhe" and s is not None:
            ev(h, 'lens.jornada.tempo["Detalhe do produto"]', s, t)
        elif tipo == "acesso":
            ev(h, f'lens.acesso["{mod}"]', 1, t)
            ev(h, f'lens.ultimo["{mod}"]', t // 1000, t)
        elif tipo == "clique":
            ev(h, f'lens.clique["{mod}"]', int(e.get("n") or 1), t)



def ms_do_carimbo(carimbo: str) -> int:
    # docker --timestamps: 2026-11-24T13:05:01.123456789Z (nanossegundos; aqui em milissegundos)
    base, _, frac = carimbo.rstrip("Z").partition(".")
    d = dt.datetime.fromisoformat(base).replace(tzinfo=dt.timezone.utc)
    return int(d.timestamp() * 1000) + int((frac + "000")[:3])


def processar(linhas, agora_ms: int):
    """Linhas novas do container (motor: carimbo, clock, ns, mensagem, nível) -> eventos (host, chave, valor, ms).
    Mesma regra do coletor-logs-docker.py: [metrica] e [uso] viram medições; as outras mensagens vão junto da próxima
    requisição em lens.logs.bruto (enviado a cada rodada, mesmo vazio: o 'Coletor parado' do Lens depende dele)."""
    eventos = []
    ev = lambda h, k, v, ms: eventos.append((h, k, v, int(ms)))
    metricas, usos, requisicoes, orfas, maior = [], [], [], [], 0
    for carimbo, _, _, msg, nivel in linhas:
        t = ms_do_carimbo(carimbo)
        maior = max(maior, t)
        if msg.startswith("[metrica] "):
            try:
                m = json.loads(msg[10:])
            except ValueError:
                continue
            m["t"] = t
            metricas.append(m)
            requisicoes.append({"t": t, "metodo": m.get("m"), "rota": m.get("r"), "status": m.get("s"), "msgs": orfas})
            orfas = []
        elif msg.startswith("[uso] "):
            try:
                lote = json.loads(msg[6:])
            except ValueError:
                continue
            for e in lote.get("e") or []:
                usos.append({"em": lote.get("em"), "t": t, "ev": e})
        elif msg.strip():
            orfas.append({"nivel": nivel, "msg": msg.strip()[:2000]})
    if orfas:
        if requisicoes:
            requisicoes[-1]["msgs"] += orfas
        else:
            requisicoes.append({"t": maior or agora_ms, "metodo": "-", "rota": "(log do container)", "status": 0, "msgs": orfas})
    medir(metricas, usos, ev)
    ev(HOST_LENS, "lens.logs.bruto", json.dumps(requisicoes, ensure_ascii=False), agora_ms)
    # Deploy: horas desde que o container subiu
    p = subprocess.run(["docker", "inspect", "-f", "{{.State.StartedAt}}", CONTAINER], capture_output=True, text=True, timeout=30)
    if p.returncode == 0 and p.stdout.strip():
        ev(HOST_LENS, "lens.deploy.idade", round((agora_ms - ms_do_carimbo(p.stdout.strip())) / 3600000, 2), agora_ms)
    return eventos, f"{len(requisicoes)} requisições, {len(metricas)} medidas, {len(usos)} eventos de uso"


def estado_inicial(pasta: str):
    """Na troca do coletor antigo: começa de onde o coletor-logs-docker.py parou (ultimo.txt, em ms), sem reenviar.
    O antigo já tratou tudo até o fim daquele milissegundo (comparava em ms), por isso o carimbo termina em 999999 ns."""
    import os
    arq = os.path.join(pasta, "ultimo.txt")
    try:
        ms = int(open(arq, encoding="utf-8").read().strip())
    except (OSError, ValueError):
        return None
    d = dt.datetime.fromtimestamp(ms / 1000, dt.timezone.utc)
    return d.strftime("%Y-%m-%dT%H:%M:%S.") + f"{(ms % 1000) * 1000000 + 999999:09d}Z"