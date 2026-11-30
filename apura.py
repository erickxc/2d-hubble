"""Regra das métricas do Apura: os logs dos containers do Apura viram medições por cliente e por grupo.

Não precisa de nada novo no Apura: lê o que ele já escreve no log.
  - Usabilidade, por cliente (grupo de hosts "2D Apura · Clientes", um host por cliente + "Todos os clientes"):
      * o log do site (nginx do apura-frontend) tem TODA chamada à API, com o número do cliente no endereço
        (/api/clientes/9/...) e o IP de quem chamou: dá requisições, acessos por tela, visitas, erros e último acesso;
      * o log do backend ("[tempo] GET ... total_ms=N ... cliente_id=N") só traz as requisições de 200 ms ou mais:
        dá o tempo das lentas. As que não aparecem nele levaram menos de 200 ms, logo estão dentro do APDEX (nota 1).
    O log só traz o número do cliente: o host nasce "Apura · Cliente 9" e ganha o nome quando ele entrar em NOMES
    (só o nome visível muda; o histórico fica).
  - Processamento e dados do ERP, por grupo (worker e "[controladoria-erp]"; grupo de hosts "2D Apura · Grupos").
A leitura do docker, o estado, o envio e a trava ficam no motor (coletor.py).
"""
from __future__ import annotations

import datetime as dt
import json
import os
import re

zabbix = None   # o motor (coletor.py) injeta a chamada à API
pasta = "."     # e a pasta de estado (para lembrar as visitas entre rodadas)

GRUPO_CLIENTES = "2D Apura · Clientes"
GRUPO_GRUPOS = "2D Apura · Grupos"
# número do cliente no Apura -> nome. O nome vem da própria linha [tempo] (cliente="Golfinho") e entra aqui sozinho;
# o que está escrito abaixo vale só até o cliente aparecer no log. 6 = SYL foi confirmado cruzando horários (30/11/2026).
NOMES: dict[str, str] = {"6": "SYL"}
TODOS = "apura-todos"         # soma de todos os clientes: é a opção "Todos os clientes" do filtro
T = 1.0                       # APDEX: até 1 s satisfeito, até 4 s tolerado, acima frustrado (meta do projeto, igual ao Lens)
SESSAO_MS = 30 * 60 * 1000    # visita: mesma pessoa (IP) no mesmo cliente sem 30 min de pausa (padrão de mercado)

# caminho depois de /api/clientes/<n> -> tela; o primeiro que casa vale
TELAS = [(r"^/controladoria/caixa/lancamentos", "Lançamentos"), (r"^/controladoria/caixa$", "Caixa"),
         (r"^/controladoria/achados", "Achados"), (r"^/controladoria/despesas", "Despesas"),
         (r"^/controladoria/fechamento", "Fechamento"), (r"^/controladoria/", "Outras")]

SITE = re.compile(r'^\S+ - \S+ \[[^\]]+\] "(\S+) /api/clientes/(\d+)(/[^ ?"]*)?\S* HTTP/[\d.]+" (\d{3}) \S+ "[^"]*" "([^"]*)" "([^"]*)"')
NOME = re.compile(r'\bcliente_id=(\d+)\b.*?\bcliente="([^"]+)"')   # desde 30/11/2026 a linha [tempo] traz o nome
TEMPO = re.compile(r"^\[tempo\] (\S+) /api/clientes/(\d+)(/[^ ?]*)?\S* (\d+) total_ms=(\d+)\b")
LOGIN = re.compile(r"^\[tempo\] POST /api/auth/login 2\d\d ")
BAIXA = re.compile(r"^grupo (\S+?),? ano \d+: baixado em ([\d.]+)s")
CONFERE = re.compile(r"^grupo (\S+?),? ano \d+: atual em ([\d.]+)s")   # conferência de um ano que já estava em dia
PUBLICADAS = re.compile(r"^grupo (\S+?),? ano \d+: .*?(\d+) linhas publicadas")
LEASE = re.compile(r"^renovação de lease falhou em ([^/\s]+)/")
PRECALCULO = re.compile(r"^\[precalculo\] ([^/\s]+)/\d+ [^:]*: (.+)")
ERP_LIDO = re.compile(r"^\[controladoria-erp\] grupo (\S+?): ERP lido em ([\d.]+)s — (\d+) linha\(s\), (\d+) nas contas sem XML")
ERP_SEM_FONTE = re.compile(r"^\[controladoria-erp\] grupo (\S+?): fonte do ERP não encontrada")
ERP_ANTIGO = re.compile(r"^\[controladoria-erp\] grupo (\S+?): arquivo do ERP antigo \(DATA_ATT (\d{4}-\d\d-\d\d)")


def tela_de(resto: str) -> str:
    for padrao, nome in TELAS:
        if re.search(padrao, resto or ""):
            return nome
    return "Outras"


def host_cliente(cid: str) -> str:
    return f"apura-cliente-{cid}"


def host_grupo(g: str) -> str:
    return "apura-grupo-" + re.sub(r"[^A-Za-z0-9_.-]", "_", g)


def nome_visivel(host: str) -> str:
    if host == TODOS:
        return "Apura · Todos os clientes"
    if host.startswith("apura-cliente-"):
        cid = host[len("apura-cliente-"):]
        return f"Apura · {NOMES.get(cid) or 'Cliente ' + cid}"
    return "Apura · " + host[len("apura-grupo-"):]


def espec_de(k: str):
    m = re.search(r'\["(.+)"\]$', k)
    a = m.group(1) if m else ""
    regras = [
        (r"^apura\.nota$", {"name": "APDEX dos usuários (nota por requisição)", "value_type": 0}),
        (r"^apura\.tela\.nota\[", {"name": f"APDEX · {a}", "value_type": 0}),
        (r"^apura\.tela\.tempo\[", {"name": f"Tela · {a} (requisições de 0,2 s ou mais)", "value_type": 0, "units": "!s"}),
        (r"^apura\.tempo$", {"name": "Tempo de resposta (requisições de 0,2 s ou mais)", "value_type": 0, "units": "!s"}),
        (r"^apura\.lenta$", {"name": "Requisição lenta, mais de 1 s (100 = lenta)", "value_type": 3, "units": "%"}),
        (r"^apura\.erro$", {"name": "Erro do servidor (100 = erro, 0 = ok)", "value_type": 3, "units": "%"}),
        (r"^apura\.visita$", {"name": "Visitas", "value_type": 3}),
        (r"^apura\.ultimo$", {"name": "Último acesso", "value_type": 3, "units": "unixtime"}),
        (r"^apura\.login$", {"name": "Logins", "value_type": 3}),
        (r"^apura\.worker\.baixa$", {"name": "Worker · tempo para baixar o ano", "value_type": 0, "units": "!s"}),
        (r"^apura\.worker\.confere$", {"name": "Worker · tempo para conferir um ano", "value_type": 0, "units": "!s"}),
        (r"^apura\.worker\.linhas$", {"name": "Worker · linhas publicadas", "value_type": 3}),
        (r"^apura\.worker\.falha$", {"name": "Worker · falha", "value_type": 3}),
        (r"^apura\.erp\.tempo$", {"name": "ERP · tempo de leitura", "value_type": 0, "units": "!s"}),
        (r"^apura\.erp\.sem_xml$", {"name": "ERP · lançamentos nas contas sem XML", "value_type": 3}),
        (r"^apura\.erp\.sem_fonte$", {"name": "ERP · fonte não encontrada (1 = sim)", "value_type": 3}),
        (r"^apura\.erp\.dias$", {"name": "ERP · dias sem atualizar o arquivo", "value_type": 3, "units": "dias"}),
    ]
    for padrao, e in regras:
        if re.search(padrao, k):
            return dict(e)
    return None


def garantir_itens(pares: set[tuple[str, str]]) -> dict:
    """Cria os hosts e itens que faltam e devolve {(host, chave): itemid}. Acerta o nome visível do host de cliente
    quando ele entra em NOMES."""
    ids, grupos = {}, {}
    por_host: dict[str, set] = {}
    for h, k in pares:
        por_host.setdefault(h, set()).add(k)
    for host, chaves in por_host.items():
        nome = nome_visivel(host)
        hs = zabbix("host.get", {"filter": {"host": host}, "output": ["hostid", "name"]})
        if hs:
            hostid = hs[0]["hostid"]
            # só troca o nome quando ele é conhecido: sem isso, uma rodada sem a linha [tempo] voltaria para "Cliente 9"
            conhecido = not host.startswith("apura-cliente-") or host[len("apura-cliente-"):] in NOMES
            if hs[0]["name"] != nome and conhecido:
                zabbix("host.update", {"hostid": hostid, "name": nome})
        else:
            gnome = GRUPO_GRUPOS if host.startswith("apura-grupo-") else GRUPO_CLIENTES
            if gnome not in grupos:
                g = zabbix("hostgroup.get", {"filter": {"name": gnome}, "output": ["groupid"]})
                grupos[gnome] = g[0]["groupid"] if g else zabbix("hostgroup.create", {"name": gnome})["groupids"][0]
            hostid = zabbix("host.create", {"host": host, "name": nome, "groups": [{"groupid": grupos[gnome]}],
                                            "description": "Apura: medições tiradas dos logs (coletor.py apura, repositório observabilidade-2d)"})["hostids"][0]
            print(f"host criado: {nome}")
        todas = sorted(chaves)
        existentes = {i["key_"]: i["itemid"] for i in zabbix("item.get", {"hostids": hostid, "filter": {"key_": todas}, "output": ["itemid", "key_"]})}
        novos = [{**espec_de(k), "key_": k, "type": 2, "hostid": hostid} for k in todas if k not in existentes and espec_de(k)]
        if novos:
            for i in range(0, len(novos), 40):
                zabbix("item.create", novos[i:i + 40])
            existentes = {i["key_"]: i["itemid"] for i in zabbix("item.get", {"hostids": hostid, "filter": {"key_": todas}, "output": ["itemid", "key_"]})}
        for k, v in existentes.items():
            ids[(host, k)] = v
    return ids


def medir_grupo(msg: str, ms: int, ev) -> bool:
    """Linhas do worker e do ERP -> medições por grupo. Devolve True se a linha virou medição."""
    m = BAIXA.match(msg)
    if m:
        ev(host_grupo(m.group(1)), "apura.worker.baixa", float(m.group(2)), ms)
        return True
    m = CONFERE.match(msg)
    if m:
        ev(host_grupo(m.group(1)), "apura.worker.confere", float(m.group(2)), ms)
        return True
    m = PUBLICADAS.match(msg)
    if m:
        ev(host_grupo(m.group(1)), "apura.worker.linhas", int(m.group(2)), ms)
        return True
    m = LEASE.match(msg)
    if m:
        ev(host_grupo(m.group(1)), "apura.worker.falha", 1, ms)
        return True
    m = PRECALCULO.match(msg)
    if m and not m.group(2).startswith("dado mudou"):
        ev(host_grupo(m.group(1)), "apura.worker.falha", 1, ms)
        return True
    m = ERP_LIDO.match(msg)
    if m:
        h = host_grupo(m.group(1))
        ev(h, "apura.erp.tempo", float(m.group(2)), ms)
        ev(h, "apura.erp.sem_xml", int(m.group(4)), ms)
        ev(h, "apura.erp.sem_fonte", 0, ms)
        ev(h, "apura.erp.dias", 0, ms)   # o "arquivo antigo" vem logo depois na mesma passada e passa por cima
        return True
    m = ERP_SEM_FONTE.match(msg)
    if m:
        ev(host_grupo(m.group(1)), "apura.erp.sem_fonte", 1, ms)
        return True
    m = ERP_ANTIGO.match(msg)
    if m:
        dia = dt.datetime.fromtimestamp(ms / 1000, dt.timezone.utc).date()
        ev(host_grupo(m.group(1)), "apura.erp.dias", (dia - dt.date.fromisoformat(m.group(2))).days, ms)
        return True
    return False


def processar(linhas, agora_ms: int):
    """Linhas novas (motor: carimbo, clock, ns, mensagem, nível) -> eventos (host, chave, valor, ms).

    APDEX e "lentas" por requisição: cada chamada do log do site vale nota 1; as lentas do log do backend (mais de 1 s
    ou erro) trocam uma nota 1 da mesma tela e cliente pela nota delas. Assim a média e a contagem saem como se o
    backend registrasse todas. Uma linha estranha é pulada e contada, sem derrubar as outras."""
    eventos, medidas, puladas = [], 0, 0
    ev = lambda h, k, v, ms: eventos.append((h, k, v, int(ms)))
    chamadas: dict[tuple, list] = {}   # (cliente, tela) -> [ms] das chamadas do site
    lentas: dict[tuple, list] = {}     # (cliente, tela) -> [(ms, nota, s)] das lentas do backend
    arq = os.path.join(pasta, "apura-visitas.json")
    try:
        with open(arq, encoding="utf-8") as f:
            vistos = json.load(f)
    except (OSError, ValueError):
        vistos = {}
    for _, clock, ns, msg, _ in linhas:
        ms = clock * 1000 + ns // 1000000
        try:
            m = NOME.search(msg) if msg.startswith("[tempo] ") else None
            if m:
                NOMES[m.group(1)] = m.group(2)
            m = SITE.match(msg)
            if m:
                _, cid, resto, status, agente, ip = m.groups()
                if "Zabbix" in agente:
                    continue
                medidas += 1
                chamadas.setdefault((cid, tela_de(resto)), []).append(ms)
                for h in (host_cliente(cid), TODOS):
                    ev(h, "apura.erro", 100 if int(status) >= 500 else 0, ms)
                    ev(h, "apura.ultimo", ms // 1000, ms)
                chave = f"{cid}|{ip}"
                if ms - vistos.get(chave, 0) > SESSAO_MS:
                    ev(host_cliente(cid), "apura.visita", 1, ms)
                    ev(TODOS, "apura.visita", 1, ms)
                vistos[chave] = ms
                continue
            m = TEMPO.match(msg)
            if m:
                _, cid, resto, status, total = m.groups()
                medidas += 1
                s, tela = int(total) / 1000.0, tela_de(resto)
                for h in (host_cliente(cid), TODOS):
                    ev(h, "apura.tempo", s, ms)
                    ev(h, f'apura.tela.tempo["{tela}"]', s, ms)
                nota = 0 if int(status) >= 500 else 1 if s <= T else 0.5 if s <= 4 * T else 0
                if nota < 1:
                    lentas.setdefault((cid, tela), []).append((ms, nota, s))
                continue
            if LOGIN.match(msg):   # no login o cliente ainda não é conhecido: conta só no total
                medidas += 1
                ev(TODOS, "apura.login", 1, ms)
                continue
            medidas += medir_grupo(msg, ms, ev)
        except (ValueError, IndexError):
            puladas += 1
    for (cid, tela), mss in chamadas.items():
        ruins = lentas.pop((cid, tela), [])
        notas = [(ms, 1, 0) for ms in mss[:max(0, len(mss) - len(ruins))]] + [(ms, n, 100 if s > T else 0) for ms, n, s in ruins]
        for ms, nota, lenta in notas:
            for h in (host_cliente(cid), TODOS):
                ev(h, "apura.nota", nota, ms)
                ev(h, f'apura.tela.nota["{tela}"]', nota, ms)
                ev(h, "apura.lenta", lenta, ms)
    for (cid, tela), ruins in lentas.items():   # lenta sem a chamada do site nesta rodada (veio na rodada anterior)
        for ms, nota, s in ruins:
            for h in (host_cliente(cid), TODOS):
                ev(h, "apura.nota", nota, ms)
                ev(h, f'apura.tela.nota["{tela}"]', nota, ms)
                ev(h, "apura.lenta", 100 if s > T else 0, ms)
    limite = (max((c * 1000 for _, c, _, _, _ in linhas), default=agora_ms)) - SESSAO_MS
    try:
        tmp = arq + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({k: v for k, v in vistos.items() if v > limite}, f)
        os.replace(tmp, arq)
    except OSError as e:
        print(f"apura: não gravou {arq}: {e}")
    return eventos, f"{medidas} medidas do Apura" + (f", {puladas} linha(s) puladas" if puladas else "")
