#!/usr/bin/env python3
"""Coletores das VPS 187 e 77 para o Zabbix: um por produto, todos sobre o mesmo motor.

Uso:  python3 coletor.py <produto>       (produtos: veja PRODUTOS abaixo)
      python3 coletor.py --teste          (testa a lógica, sem Docker nem Zabbix)

O mesmo arquivo roda nas duas VPS; cada uma põe no cron só os produtos dela ('vps' em PRODUTOS). Na 77, ZABBIX_URL
aponta para o Zabbix da 187. vps-<vps> abaixo é o host Zabbix da máquina do produto (vps-187 ou vps-77).
Cada produto tem a sua lista de containers, a sua frequência (no cron), o seu estado, a sua trava e o seu sinal de vida;
um produto com problema não afeta os outros. O que cada um faz com as linhas novas de `docker logs` (stdout e stderr):
  - logs: grava cada linha, com o horário dela, no item de texto app.log["<container>"] do host vps-<vps> (tabela
    "Logs" dos painéis). FILTRO guarda só as linhas que casam (ex.: só erros) e MAX_LINHAS limita o envio por rodada.
  - extra: regra própria do produto. O Lens (lens.py) transforma as linhas [metrica] e [uso] em APDEX, tempos e uso
    por cliente, como o antigo coletor-logs-docker.py; o Apura (apura.py) faz o mesmo com as linhas do Apura; uso.py
    mede o uso do Pregão e da Harmonização.
  - containers por nome parcial ('padroes'): quando os nomes exatos não são conhecidos, a rodada lista os containers da
    máquina (`docker ps -a`, uma vez) e fica com os que contêm algum dos padrões (sem diferenciar maiúsculas). Na
    mesma rodada, os containers da máquina que não são de nenhum produto da mesma vps saem numa linha
    "<hora> <produto>: sem produto: a, b" (informativo). Nenhum container encontrado: erro e código 1; a rodada segue.

Garantias do motor:
  - Entre rodadas nada se perde nem se repete: o estado (horário da última linha lida, por container) é gravado de forma
    atômica; valores que o Zabbix recusa (ex.: item recém-criado, que ele leva alguns segundos para aceitar) ou que não
    chegam (rede) vão para a fila de pendentes e são reenviados na rodada seguinte, por até 1 h (contada pelo horário
    da linha). Limites: acima de LIDAS linhas novas por container numa rodada, as mais antigas ficam de fora; se a rede
    cair depois de o Zabbix gravar um lote, esse lote é reenviado e pode aparecer duas vezes.
  - Zabbix fora do ar: a rodada não lê nada e sai com código 2; a seguinte recupera até 6 h para trás.
  - Só uma rodada por produto de cada vez (trava em arquivo).
  - Memória limitada: no máximo LIDAS linhas lidas por container e rodada.
  - Sinal de vida: app.log.rodada["<produto>"] recebe, a cada rodada, quantos valores foram enviados. Gatilho sugerido:
    nodata(/vps-<vps>/app.log.rodada["<produto>"],<3x a frequência>)=1.
  - Itens no host do site do produto ('host' em PRODUTOS, ex.: 2d-apura), para o navegador de produtos do painel:
    app.log.erros recebe a cada rodada quantas linhas de erro (ERROS_CONTA, fora checagens de saúde) os containers
    tiveram, inclusive 0; app.log.erro recebe as linhas em si ("<container>: ...", com o horário delas), no máximo
    MAX_ERROS por rodada. Conta sobre todas as linhas lidas, antes de FILTRO e MAX_LINHAS, e só de containers cujo
    estado avança (o que será relido não conta duas vezes). produto.cpu e produto.memoria são itens calculados (o
    Zabbix calcula a cada 1 min) com a soma de docker.container_stats.* do vps-<vps> nos containers do produto; se a
    lista de containers muda, a fórmula é atualizada na rodada seguinte. Host do produto ausente ou item recusado:
    conta como falha e a rodada segue (os logs do vps-<vps> vão do mesmo jeito).
    Gatilho sugerido (Média): sum(/<host do produto>/app.log.erros,30m)>=10 "Muitos erros nos logs: {HOST.NAME}".
  - Banco DW: na rodada do lens (a mais frequente), dw.conexao (no vps-187) recebe 1 se a 187 abre conexão TCP com DW
    em até 3 s, 0 se não. Gatilho sugerido (Alta): max(/vps-187/dw.conexao,#2)=0 "Banco DW (77) fora do alcance da VPS 187".
Saída: 0 tudo certo; 1 algum container ou envio falhou (detalhe na saída de erro); 2 Zabbix indisponível.
Arquivos em $ESTADO (padrão /PRODUCAO/2d-lens-monitor): zabbix-token.txt (lido), estado-<produto>.json,
pendentes-<produto>.json, coletor-<produto>.lock. Só biblioteca padrão do Python 3 (3.8+) e o comando docker.
"""
import json, os, re, socket, subprocess, sys, time, urllib.request
from datetime import datetime, timedelta, timezone

ZABBIX = os.environ.get('ZABBIX_URL', 'http://127.0.0.1:8080/api_jsonrpc.php')
PASTA = os.environ.get('ESTADO', '/PRODUCAO/2d-lens-monitor')
HOST = 'vps-187'
DW = ('77.37.126.180', 54320)        # banco DW (VPS 77), testado em dw.conexao
ERROS = r'error|erro|exception|traceback|fatal|critical|panic|failed|falha'
# O que conta em app.log.erros: ERROS + quedas comuns + status 5xx em linha de acesso (nginx e uvicorn trazem
# 'HTTP/1.1" 503 '); números soltos como total_ms=503 não casam
ERROS_CONTA = ERROS + r'|timeout expired|max retries|sigkill|out of memory|HTTP/[\d.]+" 5\d\d\b'
# Checagens de saúde (healthcheck do Docker, sondas do Zabbix): repetem a cada minuto e escondem o resto da tabela Logs
SAUDE = r'"GET /api/(saude|health) HTTP|\[tempo\] GET /api/saude |" "Zabbix" "'

# Por produto:
#   host        host do site no Zabbix (recebe erros, CPU e memória)
#   vps         máquina onde o produto roda e onde o cron o chama: '187' (padrão) ou '77'; define o host vps-<vps>
#   containers  nomes exatos; ou padroes: pedaços do nome, em minúsculas (resolvidos por `docker ps -a` a cada rodada)
#   cron        frequência sugerida (só documentação: quem manda é o cron; ex.: */5 * * * * python3 coletor.py price)
#   logs        se grava as linhas em app.log[...] (padrão sim); filtro: só as linhas que casam; max: MAX_LINHAS
#   ignorar     linhas que não vão para app.log[...] nem contam como erro
#   extra       regra própria (módulo com processar/garantir_itens/estado_inicial; recebe zabbix, pasta e produto)
#   site        container do site: com ele, o extra recebe só as linhas desse container (sem ele, as de todos)
# Fora de propósito: Baixar XML e Virada; do Evolution só os logs (o banco dele não).
PRODUTOS = {
    # VPS 187
    'lens':         {'host': '2d-lens', 'containers': ['2d-lens'], 'cron': '*/2', 'logs': False, 'extra': 'lens'},
    'apura':        {'host': '2d-apura', 'containers': ['apura-backend', 'apura-frontend', 'apura-worker'], 'cron': '*/5',
                     'max': 500, 'extra': 'apura', 'ignorar': SAUDE},
    'pregao':       {'host': '2d-pregao', 'containers': ['pregao-backend', 'pregao-frontend', 'pregao-watcher'],
                     'cron': '*/5', 'max': 500, 'extra': 'uso', 'site': 'pregao-frontend'},
    'hub':          {'host': '2d-2d-hub', 'containers': ['2d-hub-api-1', '2d-hub-postgres-1'], 'cron': '*/30', 'filtro': ERROS},
    'alcance':      {'host': '2d-alcance', 'containers': ['alcance-app'], 'cron': '*/30', 'filtro': ERROS},
    # cópia da Harmonização na 187: só erros (o site público, harmonizacao.plataforma2d.com.br, aponta para a 77)
    'harmonizacao-187': {'host': '2d-harmonizacao-187', 'containers': ['harmonizacao-web'], 'cron': '*/30', 'filtro': ERROS},
    'opti-web':   {'host': '2d-opti-web-187', 'containers': ['opti-web'], 'cron': '*/30', 'filtro': ERROS},
    'evolution':    {'host': '2d-evolution-2d', 'containers': ['evolution-2d-evolution-1', 'evolution-2d-redis-1'],
                     'cron': '*/30', 'filtro': ERROS},
    # VPS 77 (nomes dos containers ainda não conhecidos: por padrão)
    'price':        {'host': '2d-price', 'vps': '77', 'padroes': ['price'], 'cron': '*/5', 'filtro': ERROS},
    'metabase':     {'host': '2d-metabase', 'vps': '77', 'padroes': ['metabase'], 'cron': '*/30', 'filtro': ERROS},
    'minio':        {'host': '2d-minio', 'vps': '77', 'padroes': ['minio'], 'cron': '*/30', 'filtro': ERROS},
    # Raptor por nome exato: o padrão 'raptor' pegava também o watch_raptor_opti, que é do Opti
    'raptor':       {'host': '2d-raptor', 'vps': '77', 'containers': ['raptor', 'file_server_raptor'], 'cron': '*/30',
                     'filtro': ERROS},
    'p578':         {'host': '2d-578', 'vps': '77', 'padroes': ['578'], 'cron': '*/30', 'filtro': ERROS},
    'darj':         {'host': '2d-controle-darj-v2', 'vps': '77', 'padroes': ['darj'], 'cron': '*/30', 'filtro': ERROS},
    'book-tevah':   {'host': '2d-book-tevah', 'vps': '77', 'padroes': ['book', 'tevah'], 'cron': '*/30', 'filtro': ERROS},
    'acessos':      {'host': '2d-2d-acessos-api', 'vps': '77', 'padroes': ['acessos'], 'cron': '*/30', 'filtro': ERROS},
    # Sites públicos que rodam na 77 (harmonizacao. e optimarco.plataforma2d.com.br apontam para ela); a cópia da
    # Harmonização na 187 fica em harmonizacao-187 e a do Opti em opti-web
    'harmonizacao': {'host': '2d-harmonizacao', 'vps': '77', 'containers': ['harmonizacao-web'], 'cron': '*/5', 'max': 500,
                     'extra': 'uso'},
    'opti-77':      {'host': '2d-optimarco', 'vps': '77', 'containers': ['opti_web-flask-app-1', 'opti_web-watchdog-etl-opti-1',
                     'importar_gaxweb_opti', 'watch_raptor_opti'], 'cron': '*/30', 'filtro': ERROS},
    'alcance-77':   {'host': '2d-alcance-77', 'vps': '77', 'containers': ['alcance'], 'cron': '*/30', 'filtro': ERROS},
}
# Itens calculados no host do produto: chave -> (item de cada container no vps-<vps>, nome, value_type, unidade)
CALCULADOS = {
    'produto.cpu':     ('docker.container_stats.cpu_pct_usage', 'CPU do produto (soma dos containers)', 0, '%'),
    'produto.memoria': ('docker.container_stats.memory.usage_total', 'Memória do produto (soma dos containers)', 3, 'B'),
}
MAX_LINHAS = 200                     # padrão por container e rodada (o produto pode trocar com 'max')
LIDAS = 5000                         # teto de linhas lidas do docker por container e rodada (protege a memória)
MAX_ERROS = 50                       # linhas de erro enviadas a app.log.erro["<produto>"] por rodada (as mais recentes)
JANELA = timedelta(minutes=10)       # primeira rodada: busca os últimos 10 min
JANELA_MAX = timedelta(hours=6)      # depois de uma parada longa, no máximo 6 h para trás
VIDA_PENDENTE = 3600                 # pendentes com mais de 1 h são descartados
ANSI = re.compile(r'\x1b\[[0-9;?]*[A-Za-z]')
LINHA = re.compile(r'^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d{1,9}))?Z (.*)$')


def agora_txt():
    return f'{datetime.now():%d/%m %H:%M}'


def ler_linhas(saida, nivel):
    """Linhas do `docker logs --timestamps` -> [(carimbo com 9 casas, clock, ns, mensagem, nível)], sem cores e sem
    vazias. O carimbo com 9 casas fixas ordena como texto na mesma ordem do tempo."""
    linhas = []
    for bruta in saida.splitlines():
        m = LINHA.match(bruta)
        if not m:
            continue
        msg = ANSI.sub('', m.group(3)).strip()
        if not msg:
            continue
        frac = (m.group(2) or '0').ljust(9, '0')
        clock = int(datetime.strptime(m.group(1), '%Y-%m-%dT%H:%M:%S').replace(tzinfo=timezone.utc).timestamp())
        linhas.append((f'{m.group(1)}.{frac}Z', clock, int(frac), msg, nivel))
    return linhas


def novas(saida_out, saida_err, ultimo):
    """stdout (nível info) e stderr (nível error) em ordem de tempo, sem o que já foi lido (o --since do docker repete
    a última linha)."""
    return sorted(l for l in ler_linhas(saida_out, 'info') + ler_linhas(saida_err, 'error') if l[0] > ultimo)


def para_enviar(linhas, filtro, maximo, ignorar=None):
    """Linhas que vão para app.log[...]: as que casam com o filtro e não com `ignorar`, as `maximo` mais recentes.
    -> (linhas, descartadas)"""
    if filtro:
        linhas = [l for l in linhas if filtro.search(l[3])]
    if ignorar:
        linhas = [l for l in linhas if not ignorar.search(l[3])]
    return linhas[-maximo:], max(0, len(linhas) - maximo)


def linhas_de_erro(lidas, ignorar=None):
    """{container: linhas} -> [(linha, container)] de erro, em ordem de tempo: casam com ERROS_CONTA e não são checagem
    de saúde nem `ignorar`."""
    conta, saude = re.compile(ERROS_CONTA, re.I), re.compile(SAUDE)
    return sorted((l, c) for c, ls in lidas.items() for l in ls
                  if conta.search(l[3]) and not saude.search(l[3]) and not (ignorar and ignorar.search(l[3])))


def alcanca(endereco, espera=3):
    """1 se abre conexão TCP com (host, porta) em até `espera` segundos, 0 se não."""
    try:
        socket.create_connection(endereco, espera).close()
        return 1
    except OSError:   # recusada, sem rota, DNS ou tempo esgotado (socket.timeout é OSError)
        return 0


def horarios_unicos(linhas):
    """(clock, ns) de cada linha, sem repetir: o Zabbix guarda um valor por item e horário, e duas linhas no mesmo
    nanossegundo (uma no stdout e outra no stderr) perderiam uma. A empatada anda 1 ns."""
    saida, ant = [], None
    for _, cl, ns, _, _ in linhas:
        if ant and (cl, ns) <= ant:
            cl, ns = (ant[0], ant[1] + 1) if ant[1] < 999999999 else (ant[0] + 1, 0)
        saida.append((cl, ns))
        ant = (cl, ns)
    return saida


def desde(ultimo, agora):
    """Valor do --since: o último carimbo lido, mas nunca mais antigo que JANELA_MAX; sem estado, JANELA."""
    if not ultimo:
        return (agora - JANELA).strftime('%Y-%m-%dT%H:%M:%S.000000000Z')
    return max(ultimo, (agora - JANELA_MAX).strftime('%Y-%m-%dT%H:%M:%S.000000000Z'))


TOKEN = ''


def zabbix(metodo, params):
    corpo = json.dumps({'jsonrpc': '2.0', 'method': metodo, 'params': params, 'id': 1}).encode('utf-8')
    req = urllib.request.Request(ZABBIX, corpo, {'Content-Type': 'application/json-rpc', 'Authorization': f'Bearer {TOKEN}'})
    with urllib.request.urlopen(req, timeout=60) as r:
        resp = json.load(r)
    if 'error' in resp:
        raise RuntimeError(f"{metodo}: {resp['error'].get('data') or resp['error'].get('message')}")
    return resp['result']


def enviar(valores, push=None):
    """history.push em lotes de 200. -> (enviados, pendentes, primeiro erro). Recusados (o Zabbix marca cada valor com
    'error') e os de um lote que falhou por rede ficam pendentes; o que o Zabbix confirmou não é reenviado."""
    push = push or (lambda lote: zabbix('history.push', lote))
    enviados, pendentes, erro = 0, [], None
    for i in range(0, len(valores), 200):
        lote = valores[i:i + 200]
        try:
            res = push(lote)
        except Exception as e:          # não sabemos se chegou: o lote todo e os seguintes ficam para a próxima
            pendentes += valores[i:]
            return enviados, pendentes, str(e)
        dados = res.get('data', []) if isinstance(res, dict) else []
        for j, v in enumerate(lote):
            d = dados[j] if j < len(dados) and isinstance(dados[j], dict) else {}
            if d.get('error'):
                pendentes.append(v)
                erro = erro or d['error']
            else:
                enviados += 1
    return enviados, pendentes, erro


def gravar_json(arq, dado):
    tmp = arq + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump(dado, f, ensure_ascii=False)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, arq)


def ler_json(arq, padrao):
    try:
        with open(arq, encoding='utf-8') as f:
            return json.load(f)
    except FileNotFoundError:
        return padrao
    except ValueError:
        print(f'{agora_txt()} {os.path.basename(arq)} ilegível; ignorado', file=sys.stderr)
        return padrao


def item_de_log(hostid, chave, nome, itens, tipo=4):
    if chave not in itens:
        itens[chave] = zabbix('item.create', {'hostid': hostid, 'name': nome, 'key_': chave, 'type': 2, 'value_type': tipo,
                                              'history': '7d', 'trends': '0' if tipo == 4 else '30d',
                                              'description': 'Enviado por coletor.py (repositório 2d-hubble)'})['itemids'][0]
    return itens[chave]


def host_vps(cfg):
    return f'vps-{cfg.get("vps", "187")}'


def casa(cfg, container):
    """O container é do produto: contém algum dos 'padroes' (sem diferenciar maiúsculas) ou está em 'containers'."""
    if cfg.get('padroes'):
        return any(p.lower() in container.lower() for p in cfg['padroes'])
    return container in cfg.get('containers', [])


def sem_produto(vps, nomes):
    """Containers da máquina que não são de nenhum produto da mesma vps."""
    meus = [p for p in PRODUTOS.values() if p.get('vps', '187') == vps]
    return [n for n in nomes if not any(casa(p, n) for p in meus)]


def formula(base, containers, host=HOST):
    """Soma do último valor do item `base` de cada container no host da VPS (fórmula de item calculado)."""
    return ' + '.join(f'last(/{host}/{base}["/{c}"])' for c in containers)


def item_calculado(hostid, chave, containers, itens, formulas, host=HOST):
    """Garante o item calculado `chave` (CALCULADOS) com a fórmula dos containers: cria, ou atualiza a fórmula."""
    base, nome, tipo, unidade = CALCULADOS[chave]
    f = formula(base, containers, host)
    if chave not in itens:
        itens[chave] = zabbix('item.create', {'hostid': hostid, 'name': nome, 'key_': chave, 'type': 15, 'value_type': tipo,
                                              'delay': '1m', 'params': f, 'units': unidade, 'history': '7d', 'trends': '30d',
                                              'description': 'Criado por coletor.py (repositório 2d-hubble)'})['itemids'][0]
    elif formulas.get(chave) != f:   # os containers do produto mudaram
        zabbix('item.update', {'itemid': itens[chave], 'params': f})
    formulas[chave] = f


def rodar(nome):
    import fcntl   # só existe no Linux; aqui dentro para o --teste rodar em qualquer máquina
    global TOKEN
    cfg = PRODUTOS[nome]
    os.makedirs(PASTA, exist_ok=True)
    trava = open(os.path.join(PASTA, f'coletor-{nome}.lock'), 'w')
    try:
        fcntl.flock(trava, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 0   # rodada anterior deste produto ainda em andamento
    try:
        with open(os.path.join(PASTA, 'zabbix-token.txt'), encoding='utf-8') as f:
            TOKEN = f.read().strip()
    except OSError as e:   # sem token não há como falar com o Zabbix: mesmo caso do token recusado
        print(f'{agora_txt()} {nome}: token do Zabbix não foi lido: {e}', file=sys.stderr)
        return 2
    arq_estado = os.path.join(PASTA, f'estado-{nome}.json')
    arq_pend = os.path.join(PASTA, f'pendentes-{nome}.json')
    estado = ler_json(arq_estado, {})
    extra = __import__(cfg['extra']) if cfg.get('extra') else None
    if extra:
        extra.zabbix = zabbix
        extra.pasta = PASTA
        extra.produto = nome   # uso.py serve a mais de um produto
    vps = host_vps(cfg)
    try:
        hosts = {h['host']: h['hostid'] for h in zabbix('host.get', {'filter': {'host': [vps, cfg['host']]},
                                                                     'output': ['hostid', 'host']})}
        hostid, phost = hosts[vps], hosts.get(cfg['host'])
        itens, pitens, formulas = {}, {}, {}   # chave -> itemid no vps-187 e no host do produto; fórmula dos calculados
        for i in zabbix('item.get', {'hostids': [h for h in (hostid, phost) if h], 'searchByAny': True,
                                     'search': {'key_': ['app.log', 'dw.conexao', 'produto.']},
                                     'output': ['itemid', 'key_', 'hostid', 'params']}):
            (itens if i['hostid'] == hostid else pitens)[i['key_']] = i['itemid']
            if i['hostid'] == phost and i['key_'] in CALCULADOS:
                formulas[i['key_']] = i.get('params')
    except Exception as e:   # Zabbix fora do ar ou token recusado: nada é lido, o estado fica como está
        print(f'{agora_txt()} {nome}: Zabbix indisponível ({ZABBIX}): {e}', file=sys.stderr)
        return 2
    filtro = re.compile(cfg['filtro'], re.I) if cfg.get('filtro') else None
    ignorar = re.compile(cfg['ignorar']) if cfg.get('ignorar') else None
    maximo = cfg.get('max', MAX_LINHAS)
    agora = datetime.now(timezone.utc)
    falhas, valores, resumo = 0, [], []
    if not phost:   # sem o host do produto, só os erros, CPU e memória ficam de fora
        falhas += 1
        print(f'{agora_txt()} {nome}: host {cfg["host"]} não existe no Zabbix; erros, CPU e memória ficam de fora', file=sys.stderr)

    # 0. Containers por padrão: resolvidos na máquina, com uma linha informativa para os que não são de ninguém
    containers = cfg.get('containers', [])
    if cfg.get('padroes'):
        try:
            r = subprocess.run(['docker', 'ps', '-a', '--format', '{{.Names}}'], capture_output=True, text=True,
                               encoding='utf-8', errors='replace', timeout=60)
            if r.returncode != 0:
                raise RuntimeError(f'docker ps falhou: {r.stderr.strip()[:200]}')
            nomes = r.stdout.split()
        except Exception as e:
            print(f'{agora_txt()} {nome}: {e}', file=sys.stderr)
            nomes = []
        containers = sorted(n for n in nomes if casa(cfg, n))
        sobra = sem_produto(cfg.get('vps', '187'), nomes)
        if sobra:
            print(f'{agora_txt()} {nome}: sem produto: {", ".join(sobra)}')
        if not containers:
            falhas += 1
            print(f'{agora_txt()} {nome}: nenhum container com {", ".join(cfg["padroes"])} no nome', file=sys.stderr)

    # 1. Lê as linhas novas de cada container e monta os valores (o estado só é gravado depois do envio)
    lidas = {}
    for c in containers:
        ultimo = estado.get(c) or (extra.estado_inicial(PASTA) if extra and hasattr(extra, 'estado_inicial') else '') or ''
        try:
            r = subprocess.run(['docker', 'logs', '--since', desde(ultimo, agora), '--tail', str(LIDAS), '--timestamps', c],
                               capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=120)
            if r.returncode != 0:
                raise RuntimeError(f'docker logs falhou: {r.stderr.strip()[:200]}')
            lidas[c] = novas(r.stdout, r.stderr, ultimo)
        except Exception as e:   # um container com problema não para os outros
            falhas += 1
            print(f'{agora_txt()} {nome}/{c}: {e}', file=sys.stderr)
            continue
        if cfg.get('logs', True) and lidas[c]:
            linhas, descartadas = para_enviar(lidas[c], filtro, maximo, ignorar)
            if linhas:
                try:
                    iid = item_de_log(hostid, f'app.log["{c}"]', f'Logs · {c}', itens)
                    valores += [{'itemid': iid, 'clock': cl, 'ns': ns, 'value': l[3][:2000]}
                                for l, (cl, ns) in zip(linhas, horarios_unicos(linhas))]
                except Exception as e:
                    falhas += 1
                    print(f'{agora_txt()} {nome}/{c}: não criou o item de log: {e}', file=sys.stderr)
                    lidas.pop(c)   # sem item, não avança: a próxima rodada tenta de novo
                    continue
            resumo.append(f'{c} {len(linhas)} linha(s)' + (f' ({descartadas} acima do teto de {maximo})' if descartadas else ''))
    if extra:
        try:
            todas = sorted(l for c in lidas if c == cfg.get('site', c) for l in lidas[c])
            eventos, frase = extra.processar(todas, int(agora.timestamp() * 1000))
            ids = extra.garantir_itens({(h, k) for h, k, _, _ in eventos})
            seq = {}
            for h, k, v, ms in eventos:
                iid = ids.get((h, k))
                if not iid:
                    print(f'{agora_txt()} {nome}: sem item no Zabbix, ignorado: {h}|{k}', file=sys.stderr)
                    continue
                seq[iid] = seq.get(iid, 0) + 1
                valores.append({'itemid': iid, 'value': str(v), 'clock': ms // 1000, 'ns': (ms % 1000) * 1000000 + seq[iid]})
            resumo.append(frase)
        except Exception as e:
            falhas += 1
            print(f'{agora_txt()} {nome}: regra do produto falhou: {e}', file=sys.stderr)
            # Só métricas (Lens): não avança, a próxima rodada relê. Com logs junto (Apura): os logs desta rodada já
            # estão em `valores`; avança para não reenviá-los em dobro, e as métricas desta rodada ficam de fora.
            if not cfg.get('logs', True):
                lidas = {}

    # Erros dos logs: só dos containers em `lidas`, os que avançam o estado (os outros serão relidos e contados depois)
    erros, agora_s = linhas_de_erro(lidas, ignorar), int(agora.timestamp())
    if phost:
        try:
            iid = item_de_log(phost, 'app.log.erros', 'Linhas de erro nos logs (por rodada)', pitens, tipo=3)
            valores.append({'itemid': iid, 'clock': agora_s, 'value': str(len(erros))})
            if erros:
                iid = item_de_log(phost, 'app.log.erro', 'Erros nos logs', pitens)
                ultimas = erros[-MAX_ERROS:]
                valores += [{'itemid': iid, 'clock': cl, 'ns': ns, 'value': f'{c}: {l[3]}'[:2000]}
                            for (l, c), (cl, ns) in zip(ultimas, horarios_unicos([l for l, _ in ultimas]))]
        except Exception as e:
            falhas += 1
            print(f'{agora_txt()} {nome}: não criou o item de erros em {cfg["host"]}: {e}', file=sys.stderr)
        for chave in (CALCULADOS if containers else ()):   # sem container, não há o que somar
            try:
                item_calculado(phost, chave, containers, pitens, formulas, vps)
            except Exception as e:
                falhas += 1
                print(f'{agora_txt()} {nome}: não criou/atualizou {chave} em {cfg["host"]}: {e}', file=sys.stderr)
    if nome == 'lens':   # a rodada mais frequente (*/2) testa o banco DW por todos os produtos
        try:
            iid = item_de_log(hostid, 'dw.conexao', 'Banco DW (77) alcançável pela VPS 187', itens, tipo=3)
            valores.append({'itemid': iid, 'clock': agora_s, 'value': str(alcanca(DW))})
        except Exception as e:
            falhas += 1
            print(f'{agora_txt()} {nome}: não criou o item dw.conexao: {e}', file=sys.stderr)

    # 2. Envia pendentes da rodada anterior (até 1 h) + os novos; o que não entrar vira pendente
    limite = int(time.time()) - VIDA_PENDENTE
    antigos = [v for v in ler_json(arq_pend, []) if v.get('itemid') and v.get('clock', 0) > limite]
    enviados, pendentes, erro = enviar(antigos + valores)
    gravar_json(arq_pend, pendentes)
    for c, linhas in lidas.items():
        if linhas:
            estado[c] = linhas[-1][0]
    gravar_json(arq_estado, estado)
    if erro:
        falhas += 1
        print(f'{agora_txt()} {nome}: {len(pendentes)} valor(es) para reenviar: {erro}', file=sys.stderr)

    # 3. Sinal de vida
    try:
        iid = item_de_log(hostid, f'app.log.rodada["{nome}"]', f'Coletor {nome} · valores enviados na rodada', itens, tipo=3)
        _, pend, e = enviar([{'itemid': iid, 'clock': agora_s, 'value': str(enviados)}])
        if pend:
            raise RuntimeError(e)
    except Exception as e:
        print(f'{agora_txt()} {nome}: sinal de vida não foi (item recém-criado entra na próxima rodada): {e}', file=sys.stderr)
    if resumo or enviados:
        print(f'{agora_txt()} {nome}: {enviados} valor(es) enviados; ' + '; '.join(resumo))
    return 1 if falhas else 0


def teste():
    out = ('2026-11-24T12:00:00.123456789Z \x1b[32mINFO\x1b[0m servidor no ar\n'
           'linha sem carimbo\n'
           '2026-11-24T12:00:01Z    \n'
           '2026-11-24T12:00:03.5Z depois do erro\n')
    err = '2026-11-24T12:00:02.000000001Z Traceback (most recent call last)\n'
    l = ler_linhas(out, 'info')
    assert [x[3] for x in l] == ['INFO servidor no ar', 'depois do erro'], l
    assert l[0][1] == 1795521600 and l[0][2] == 123456789, l[0]
    assert l[1][0] == '2026-11-24T12:00:03.500000000Z' and l[1][2] == 500000000, l[1]
    # stdout e stderr intercalados pelo horário, com o nível; o último lido não volta
    n = novas(out, err, '')
    assert [(x[3], x[4]) for x in n] == [('INFO servidor no ar', 'info'), ('Traceback (most recent call last)', 'error'),
                                         ('depois do erro', 'info')], n
    assert [x[3] for x in novas(out, err, '2026-11-24T12:00:02.000000001Z')] == ['depois do erro']
    # teto e filtro
    assert [x[3] for x in para_enviar(n, None, 2)[0]] == ['Traceback (most recent call last)', 'depois do erro']
    assert para_enviar(n, None, 2)[1] == 1
    assert [x[3] for x in para_enviar(n, re.compile(ERROS, re.I), 10)[0]] == ['Traceback (most recent call last)', 'depois do erro']
    # mesmo nanossegundo no stdout e no stderr: a segunda anda 1 ns
    empate = novas('2026-11-24T12:00:00.000000005Z out\n', '2026-11-24T12:00:00.000000005Z err\n', '')
    assert horarios_unicos(empate) == [(1795521600, 5), (1795521600, 6)], horarios_unicos(empate)
    # --since
    agora = datetime(2026, 11, 24, 12, 0, tzinfo=timezone.utc)
    assert desde('', agora) == '2026-11-24T11:50:00.000000000Z'
    assert desde('2026-11-24T11:58:00.000000000Z', agora) == '2026-11-24T11:58:00.000000000Z'
    assert desde('2026-11-20T00:00:00.000000000Z', agora) == '2026-11-24T06:00:00.000000000Z'
    # envio: recusados viram pendentes; falha de rede deixa o lote e os seguintes pendentes, sem reenviar o que entrou
    vs = [{'itemid': '1', 'clock': i, 'value': str(i)} for i in range(450)]
    assert enviar(vs, lambda lote: {'response': 'success', 'data': [{} for _ in lote]}) == (450, [], None)
    e, p, erro = enviar(vs[:3], lambda lote: {'response': 'success', 'data': [{}, {'error': 'Item is not in configuration cache.'}, {}]})
    assert (e, [v['value'] for v in p], erro) == (2, ['1'], 'Item is not in configuration cache.')
    chamadas = []
    def cai_no_segundo(lote):
        chamadas.append(len(lote))
        if len(chamadas) == 2:
            raise OSError('rede caiu')
        return {'response': 'success', 'data': [{} for _ in lote]}
    e, p, erro = enviar(vs, cai_no_segundo)
    assert e == 200 and [v['value'] for v in p] == [str(i) for i in range(200, 450)] and erro == 'rede caiu', (e, len(p), erro)
    # arquivos
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        arq = os.path.join(d, 'e.json')
        gravar_json(arq, {'a': 'ç'})
        assert ler_json(arq, {}) == {'a': 'ç'}
        open(arq, 'w').write('{quebrado')
        assert ler_json(arq, {'vazio': 1}) == {'vazio': 1}
    # regra do Lens: as mesmas medições do coletor antigo
    import lens
    lens.subprocess = type('S', (), {'run': staticmethod(lambda *a, **k: type('R', (), {'returncode': 1, 'stdout': ''})())})
    linhas = novas('2026-11-24T12:00:00.100000000Z [metrica] {"r":"/api/:empresa/historia","m":"GET","s":200,"ms":812,"em":"quality","e":{"margem":1080}}\n'
                   '2026-11-24T12:00:01.000000000Z [uso] {"em":"quality","e":[{"t":"tela","m":"Visão geral","ms":1430,"i":1},{"t":"acesso","m":"SKUs"}]}\n',
                   '2026-11-24T12:00:00.050000000Z falha ao ler cache\n', '')
    eventos, frase = lens.processar(linhas, 1795521700000)
    ev = {(h, k): v for h, k, v, _ in eventos}
    assert ev[('Quality', 'lens.nota')] == 1 and ev[('Quality', 'lens.modulo.nota["Visão geral"]')] == 1, ev
    assert ev[('Quality', 'lens.rota.tempo["GET /api/:empresa/historia"]')] == 0.812
    assert ev[('Quality', 'lens.etapa.tempo["margem"]')] == 1.08
    assert ev[('Quality', 'lens.tela.tempo["Visão geral"]')] == 1.43 and ev[('Quality', 'lens.visita')] == 1
    assert ev[('Quality', 'lens.acesso["SKUs"]')] == 1
    bruto = json.loads(ev[('2d-lens', 'lens.logs.bruto')])
    assert bruto[0]['rota'] == '/api/:empresa/historia' and bruto[0]['msgs'] == [{'nivel': 'error', 'msg': 'falha ao ler cache'}], bruto
    assert lens.estado_inicial('/nao/existe') is None
    # troca do coletor antigo: ele comparava em ms, então tudo até o fim do milissegundo do ultimo.txt já foi enviado
    with tempfile.TemporaryDirectory() as d:
        open(os.path.join(d, 'ultimo.txt'), 'w').write('1795521600123\n')
        ini = lens.estado_inicial(d)
        assert ini == '2026-11-24T12:00:00.123999999Z', ini
        assert novas('2026-11-24T12:00:00.123456789Z mesma ms\n2026-11-24T12:00:00.124000000Z nova\n', '', ini)[0][3] == 'nova'
    # APDEX (T por módulo): até T vale 1, até 4T vale 0,5, acima 0; status 500 vale 0; health fica fora
    def notas(*ms):
        ls = novas(''.join(f'2026-11-24T12:00:0{i}.000000000Z [metrica] {json.dumps(m)}\n' for i, m in enumerate(ms)), '', '')
        return [v for h, k, v, _ in lens.processar(ls, 1795521700000)[0] if k == 'lens.nota']
    r = '/api/:empresa/historia'   # Visão geral, T = 1 s
    assert notas({'r': r, 's': 200, 'ms': 1000}, {'r': r, 's': 200, 'ms': 4000}, {'r': r, 's': 200, 'ms': 4001},
                 {'r': r, 's': 500, 'ms': 10}, {'r': '/api/health', 's': 200, 'ms': 10}) == [1, 0.5, 0, 0]
    b = '/api/:empresa/sugestoes'  # Busca, T = 0,3 s
    assert notas({'r': b, 's': 200, 'ms': 300}, {'r': b, 's': 200, 'ms': 301}, {'r': b, 's': 200, 'ms': 1200},
                 {'r': b, 's': 200, 'ms': 1201}) == [1, 0.5, 0.5, 0]
    # carimbo em ms: o nanossegundo é truncado; sem fração ou com fração curta
    assert lens.ms_do_carimbo('2026-11-24T12:00:00.123999999Z') == 1795521600123
    assert lens.ms_do_carimbo('2026-11-24T12:00:00Z') == 1795521600000
    assert lens.ms_do_carimbo('2026-11-24T12:00:00.5Z') == 1795521600500
    # atraso em dias úteis (segunda a sábado): a esperada é ontem; na segunda, o sábado
    import datetime as _dt
    real = lens.dt
    try:
        for hoje, fim, atraso in [('2026-11-23', '2026-11-21', 0),   # segunda, dados até sábado: em dia
                                  ('2026-11-23', '2026-11-20', 1),   # segunda, dados até sexta: falta o sábado
                                  ('2026-11-22', '2026-11-21', 0),   # domingo, dados até sábado
                                  ('2026-11-22', '2026-11-20', 1),   # domingo, dados até sexta
                                  ('2026-11-24', '2026-11-21', 1),   # terça, dados até sábado: o domingo não conta
                                  ('2026-11-25', '2026-11-23', 1)]:  # quarta, dados até segunda
            class Dia(_dt.date):
                @classmethod
                def today(cls, _h=hoje):
                    return _dt.date.fromisoformat(_h)
            lens.dt = type('DT', (), {'date': Dia, 'timedelta': _dt.timedelta})
            assert lens.atraso_dias_uteis(fim) == atraso, (hoje, fim, lens.atraso_dias_uteis(fim))
    finally:
        lens.dt = real
    # regra do Apura, com linhas reais dos logs (30/11/2026)
    import apura
    moz = '"https://apura.plataforma2d.com.br/" "Mozilla/5.0 (Windows NT 10.0)"'
    reais = [
        f'10.100.0.1 - - [30/Nov/2026:12:00:00 +0000] "GET /api/clientes/9/controladoria/caixa/lancamentos?ano=2026 HTTP/1.1" 200 812 {moz} "177.54.18.196"',
        f'10.100.0.1 - - [30/Nov/2026:12:00:01 +0000] "GET /api/clientes/9/controladoria/caixa/lancamentos?ano=2026 HTTP/1.1" 200 812 {moz} "177.54.18.196"',
        f'10.100.0.1 - - [30/Nov/2026:12:00:02 +0000] "GET /api/clientes/6/controladoria/achados?ano=2026 HTTP/1.1" 200 812 {moz} "200.1.2.3"',
        f'10.100.0.1 - - [30/Nov/2026:12:00:03 +0000] "GET /api/clientes/6/controladoria/caixa?ano=2026 HTTP/1.1" 500 12 {moz} "200.1.2.3"',
        '10.100.0.1 - - [30/Nov/2026:12:00:04 +0000] "GET /api/clientes/6/controladoria/caixa HTTP/1.1" 200 864 "-" "Zabbix" "172.16.7.4"',
        '[tempo] GET /api/clientes/9/controladoria/caixa/lancamentos?ano,linha,mes 200 total_ms=505 sessao_ms=1 rota_ms=504 cliente_id=9',
        '[tempo] GET /api/clientes/6/controladoria/achados?agrupar,ano,pagina,por_pagina,status,tipo 200 total_ms=3492 sessao_ms=2 rota_ms=3490 cliente_id=6',
        '[tempo] GET /api/clientes/6/controladoria/caixa?ano,mes 500 total_ms=120 sessao_ms=0 rota_ms=120 cliente_id=6',
        '[tempo] GET /api/admin/implantacao 200 total_ms=8194 sessao_ms=2 rota_ms=8192 cliente_id=-',
        '[tempo] GET /api/saude 200 total_ms=214 sessao_ms=0 rota_ms=214 cliente_id=-',
        '[tempo] POST /api/auth/login 200 total_ms=532 sessao_ms=0 rota_ms=532 cliente_id=-',
        'grupo lupi, ano 2026: baixado em 193.3s',
        'grupo lupi ano 2026: 724 objeto(s), 724 cache, 0 download(s), 1092214 linhas publicadas; leitura_indice=1.2s',
        "renovação de lease falhou em lupi/2026: OperationalError('database is locked')",
        '[precalculo] MULTIMARCAS/2026 empresa 3: Can only string multiply by an integer.',
        '[precalculo] dado mudou durante a passada; recomeçando pelo ano corrente',
        '[controladoria-erp] grupo AUTOSUL: ERP lido em 3.7s — 38568 linha(s), 885 nas contas sem XML',
        '[controladoria-erp] grupo CATIVO: fonte do ERP não encontrada (dw2d/bi/Cativo_CONTROLADORIA.parquet); segue só com XML',
        '[controladoria-erp] grupo APRES: arquivo do ERP antigo (DATA_ATT 2026-10-26, mais de 7 dias)',
        'grupo IBAD, ano 2015: atual em 6.1s',
        'INFO:     127.0.0.1:44038 - "GET /api/saude HTTP/1.1" 200 OK',
    ]
    ls = novas(''.join(f'2026-11-30T12:00:{i:02d}.000000000Z {r}\n' for i, r in enumerate(reais)), '', '')
    with tempfile.TemporaryDirectory() as d:
        apura.pasta = d
        eventos, frase = apura.processar(ls, 1796040000000)
        ev = {}
        for h, k, v, _ in eventos:
            ev.setdefault((h, k), []).append(v)
        # contagem pelo site (completo); as lentas do backend trocam notas 1 da mesma tela e cliente
        assert ev[('apura-cliente-9', 'apura.nota')] == [1, 1] and ev[('apura-cliente-9', 'apura.visita')] == [1], ev
        assert ev[('apura-cliente-9', 'apura.tela.tempo["Lançamentos"]')] == [0.505]
        assert ev[('apura-cliente-6', 'apura.nota')] == [0.5, 0] and ev[('apura-cliente-6', 'apura.lenta')] == [100, 0]
        assert ev[('apura-cliente-6', 'apura.erro')] == [0, 100] and ev[('apura-cliente-6', 'apura.tela.nota["Achados"]')] == [0.5]
        assert ev[('apura-todos', 'apura.nota')] == [1, 1, 0.5, 0] and ev[('apura-todos', 'apura.visita')] == [1, 1]
        assert ev[('apura-todos', 'apura.login')] == [1] and not any(h == 'apura-equipe' for h, _ in ev)   # admin e saúde ficam de fora
        assert frase == '16 medidas do Apura', frase
        # mesma pessoa no mesmo cliente em menos de 30 min: não é visita nova (lembrado entre rodadas)
        de_novo = novas(f'2026-11-30T12:20:00.000000000Z {reais[0]}\n', '', '')
        assert not [e for e in apura.processar(de_novo, 0)[0] if e[1] == 'apura.visita']
        depois = novas(f'2026-11-30T13:00:00.000000000Z {reais[0]}\n', '', '')
        assert len([e for e in apura.processar(depois, 0)[0] if e[1] == 'apura.visita']) == 2   # cliente + todos
    assert ev[('apura-grupo-lupi', 'apura.worker.baixa')] == [193.3] and ev[('apura-grupo-lupi', 'apura.worker.linhas')] == [1092214]
    assert ev[('apura-grupo-lupi', 'apura.worker.falha')] == [1] and ev[('apura-grupo-MULTIMARCAS', 'apura.worker.falha')] == [1]
    assert ev[('apura-grupo-AUTOSUL', 'apura.erp.tempo')] == [3.7] and ev[('apura-grupo-AUTOSUL', 'apura.erp.sem_xml')] == [885]
    assert ev[('apura-grupo-AUTOSUL', 'apura.erp.sem_fonte')] == [0] and ev[('apura-grupo-CATIVO', 'apura.erp.sem_fonte')] == [1]
    assert ev[('apura-grupo-APRES', 'apura.erp.dias')] == [35] and ev[('apura-grupo-AUTOSUL', 'apura.erp.dias')] == [0]
    assert ev[('apura-grupo-IBAD', 'apura.worker.confere')] == [6.1]
    assert all(apura.espec_de(k) for _, k in ev), [k for _, k in ev if not apura.espec_de(k)]
    assert apura.nome_visivel('apura-cliente-9') == 'Apura · Cliente 9' and apura.nome_visivel('apura-grupo-lupi') == 'Apura · lupi'
    apura.NOMES['9'] = 'MANIACAR'
    assert apura.nome_visivel('apura-cliente-9') == 'Apura · MANIACAR'
    apura.NOMES.clear()
    # o nome do cliente vem da própria linha de tempo (formato novo de 30/11/2026)
    with tempfile.TemporaryDirectory() as d:
        apura.pasta = d
        novo = '[tempo] GET /api/clientes/3/controladoria/caixa?ano,lojas,mes 200 total_ms=225 sessao_ms=74 rota_ms=150 cliente_id=3 grupo=golfinho cliente="Golfinho" usuario="Golfinho - Raptor"'
        ev3 = apura.processar(novas(f'2026-11-30T19:27:15.000000000Z {novo}\n', '', ''), 0)[0]
        assert apura.nome_visivel('apura-cliente-3') == 'Apura · Golfinho' and ('apura-cliente-3', 'apura.tempo', 0.225) in [e[:3] for e in ev3]
    apura.NOMES.clear()
    # linhas de saúde não vão para a tabela Logs; as outras vão
    ign = re.compile(SAUDE)
    assert [x[3] for x in para_enviar(ls, None, 100, ign)[0]] == [x[3] for x in ls if x[3] not in (reais[4], reais[9], reais[20])]
    assert not ign.search('10.100.0.1 - - [30/Nov/2026:18:04:04 +0000] "GET / HTTP/1.1" 200 1964 "-" "Mozilla" "1.2.3.4"')
    assert ign.search('10.100.0.1 - - [30/Nov/2026:18:04:04 +0000] "GET / HTTP/1.1" 200 1964 "-" "Zabbix" "172.16.7.4"')
    # contagem de erros: o que casa e o que não casa
    contam = ['[erro] POST /api/clientes/3/importar: falhou', 'Traceback (most recent call last)',
              'psycopg: timeout expired', 'Max retries exceeded with url: /token', 'Worker (pid:12) was sent SIGKILL!',
              'Killed process 812 (python3): out of memory',
              '10.100.0.1 - - [01/Dec/2026:10:00:00 +0000] "POST /api/auth/login HTTP/1.1" 503 190 "-" "Mozilla" "1.2.3.4"',
              'INFO:     10.100.0.5:4410 - "POST /api/auth/login HTTP/1.1" 503 Service Unavailable']
    nao = ['Nenhuma agenda com timeout encontrada', 'INFO:     127.0.0.1:44038 - "GET /api/saude HTTP/1.1" 503 Service Unavailable',
           reais[4], '[tempo] GET /api/clientes/9/controladoria/caixa 200 total_ms=503 sessao_ms=1 rota_ms=502 cliente_id=9',
           '10.100.0.1 - - [01/Dec/2026:10:00:00 +0000] "GET / HTTP/1.1" 200 503 "-" "Mozilla" "1.2.3.4"']
    ls2 = novas(''.join(f'2026-12-01T10:00:{i:02d}.000000000Z {r}\n' for i, r in enumerate(contam + nao)), '', '')
    assert [l[3] for l, _ in linhas_de_erro({'x': ls2})] == contam, linhas_de_erro({'x': ls2})
    assert [l[3] for l, _ in linhas_de_erro({'apura-backend': ls}, re.compile(SAUDE))] == [reais[3], reais[13]]
    # vários containers: ordem de tempo, cada linha com o seu container
    a = novas('2026-12-01T10:00:02.000000000Z erro b\n', '', '')
    b = novas('2026-12-01T10:00:01.000000000Z erro a\n', '', '')
    assert [(l[3], c) for l, c in linhas_de_erro({'w': a, 'k': b})] == [('erro a', 'k'), ('erro b', 'w')]
    # banco: porta aberta 1, porta fechada 0 (sem exceção)
    srv = socket.socket()
    srv.bind(('127.0.0.1', 0))
    srv.listen(8)   # ninguém aceita: cada teste ocupa uma vaga da fila
    aberta = srv.getsockname()
    assert alcanca(aberta, 1) == 1
    fechada = socket.socket()
    fechada.bind(('127.0.0.1', 0))
    porta_fechada = fechada.getsockname()
    fechada.close()
    assert alcanca(porta_fechada, 1) == 0
    # desempate no último nanossegundo do segundo: passa para o segundo seguinte
    assert horarios_unicos(novas('2026-11-24T12:00:00.999999999Z a\n', '2026-11-24T12:00:00.999999999Z b\n', '')) == \
        [(1795521600, 999999999), (1795521601, 0)]
    # sem o arquivo do token a rodada sai com 2 (Zabbix indisponível), sem erro solto
    global PASTA, DW, zabbix, subprocess
    pasta_real, fcntl_real, dw_real, zabbix_real, sub_real = PASTA, sys.modules.get('fcntl'), DW, zabbix, subprocess
    processar_real, garantir_real = lens.processar, lens.garantir_itens
    sys.modules['fcntl'] = type('F', (), {'LOCK_EX': 2, 'LOCK_NB': 4, 'flock': staticmethod(lambda *a: None)})
    try:
        with tempfile.TemporaryDirectory() as d:
            PASTA = d
            assert rodar('hub') == 2
        # rodada do Lens com Zabbix e docker de mentira: a regra falha (só métricas, não avança) e os erros não contam;
        # na rodada seguinte as mesmas linhas são relidas e contam uma vez; na terceira, nada novo
        enviados, criados, atualizados = [], {}, []
        hosts = [{'hostid': '1', 'host': 'vps-187'}, {'hostid': '2', 'host': '2d-lens'}]
        def zabbix_falso(metodo, params):
            if metodo == 'host.get':
                return [h for h in hosts if h['host'] in params['filter']['host']]
            if metodo == 'item.get':
                return [{'itemid': k, 'key_': k, 'hostid': p['hostid'], 'params': p.get('params', '')}
                        for k, p in criados.items() if p['hostid'] in params['hostids']]
            if metodo == 'item.create':
                criados[params['key_']] = params
                return {'itemids': [params['key_']]}
            if metodo == 'item.update':
                atualizados.append(params)
                criados[params['itemid']]['params'] = params['params']
                return {'itemids': [params['itemid']]}
            enviados.extend(params)
            return {'data': [{} for _ in params]}
        saida = '2026-12-01T10:00:00.000000000Z OperationalError(timeout expired)\n2026-12-01T10:00:01.000000000Z [metrica] {}\n'
        R = type('R', (), {'returncode': 0, 'stdout': saida, 'stderr': ''})
        zabbix, DW = zabbix_falso, aberta
        subprocess = type('S', (), {'run': staticmethod(lambda *a, **k: R())})
        lens.garantir_itens = lambda chaves: {}
        def quebra(*a):
            raise ValueError('regra quebrou')
        def rodada():
            enviados.clear()
            rodar('lens')
            return ({v['itemid']: v['value'] for v in enviados if v['itemid'] in ('app.log.erros', 'dw.conexao')},
                    [v['value'] for v in enviados if v['itemid'] == 'app.log.erro'])
        cpu_lens = 'last(/vps-187/docker.container_stats.cpu_pct_usage["/2d-lens"])'
        with tempfile.TemporaryDirectory() as d:
            PASTA = d
            open(os.path.join(d, 'zabbix-token.txt'), 'w').write('x')
            lens.processar = quebra
            assert rodada() == ({'app.log.erros': '0', 'dw.conexao': '1'}, []), enviados
            # erros e calculados no host do produto; dw.conexao e sinal de vida no vps-187
            assert {k: p['hostid'] for k, p in criados.items()} == {'app.log.erros': '2', 'produto.cpu': '2', 'produto.memoria': '2',
                                                                  'dw.conexao': '1', 'app.log.rodada["lens"]': '1'}, criados
            c = criados['produto.cpu']
            assert (c['type'], c['value_type'], c['delay'], c['units'], c['params']) == (15, 0, '1m', '%', cpu_lens), c
            m = criados['produto.memoria']
            assert (m['value_type'], m['units'], m['params']) == \
                (3, 'B', 'last(/vps-187/docker.container_stats.memory.usage_total["/2d-lens"])'), m
            lens.processar = lambda linhas, ms: ([], 'nada')
            assert rodada() == ({'app.log.erros': '1', 'dw.conexao': '1'}, ['2d-lens: OperationalError(timeout expired)']), enviados
            assert criados['app.log.erro']['hostid'] == '2' and not atualizados   # fórmula igual: sem item.update
            # containers mudaram: a fórmula é atualizada uma vez, sem recriar o item
            criados['produto.cpu']['params'] = 'last(/vps-187/docker.container_stats.cpu_pct_usage["/antigo"])'
            assert rodada()[0]['app.log.erros'] == '0'
            assert atualizados == [{'itemid': 'produto.cpu', 'params': cpu_lens}], atualizados
            DW = porta_fechada
            assert rodada()[0]['dw.conexao'] == '0' and len(atualizados) == 1
            # host do produto ausente: a rodada segue (dw.conexao vai), conta a falha e não manda erros
            hosts.pop()
            enviados.clear()
            assert rodar('lens') == 1
            assert [v['itemid'] for v in enviados if v['itemid'] in ('dw.conexao', 'app.log.erros')] == ['dw.conexao'], enviados
        # containers por padrão (VPS 77): casa por pedaço do nome, sem diferenciar maiúsculas; sobra = de nenhum produto
        nomes = ['price-api-1', 'Price-Web', 'metabase', 'minio', 'raptor', 'p578-web', 'controle-darj-v2',
                 'book-tevah-front', '2d-acessos-api', 'portainer', '2d-hub-api-1', 'watch_raptor_opti', 'harmonizacao-web',
                 'alcance']
        assert sorted(n for n in nomes if casa(PRODUTOS['price'], n)) == ['Price-Web', 'price-api-1']
        assert [n for n in nomes if casa(PRODUTOS['book-tevah'], n)] == ['book-tevah-front']
        assert [n for n in nomes if casa(PRODUTOS['raptor'], n)] == ['raptor']   # watch_raptor_opti é do Opti
        assert [n for n in nomes if casa(PRODUTOS['opti-77'], n)] == ['watch_raptor_opti']
        assert sem_produto('77', nomes) == ['portainer', '2d-hub-api-1']   # o hub é da 187: não conta para a 77
        assert sem_produto('187', ['2d-hub-api-1', 'opti-web', 'harmonizacao-web', 'zabbix-server']) == ['zabbix-server']
        assert PRODUTOS['harmonizacao']['vps'] == '77' and PRODUTOS['harmonizacao-187'].get('extra') is None
        assert all(p.get('vps', '187') in ('187', '77') for p in PRODUTOS.values())
        assert 'baixar-xml' not in PRODUTOS and PRODUTOS['harmonizacao'].get('filtro') is None
        # rodada do price: itens de log, sinal de vida e fórmulas no vps-77; sem dw.conexao; linha "sem produto"
        import contextlib, io
        def sub_falso(args, **k):
            if args[1] == 'ps':
                return type('R', (), {'returncode': 0, 'stdout': '\n'.join(nomes) + '\n', 'stderr': ''})()
            return type('R', (), {'returncode': 0, 'stdout': f'2026-12-01T10:00:00.000000000Z falha em {args[-1]}\n',
                                  'stderr': ''})()
        subprocess = type('S', (), {'run': staticmethod(sub_falso)})
        hosts[:] = [{'hostid': '7', 'host': 'vps-77'}, {'hostid': '8', 'host': '2d-price'}, {'hostid': '1', 'host': 'vps-187'}]
        criados.clear()
        with tempfile.TemporaryDirectory() as d:
            PASTA = d
            open(os.path.join(d, 'zabbix-token.txt'), 'w').write('x')
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                assert rodar('price') == 0
            assert f'price: sem produto: portainer, 2d-hub-api-1' in out.getvalue(), out.getvalue()
            assert {k: p['hostid'] for k, p in criados.items()} == {
                'app.log["Price-Web"]': '7', 'app.log["price-api-1"]': '7', 'app.log.erros': '8', 'app.log.erro': '8',
                'produto.cpu': '8', 'produto.memoria': '8', 'app.log.rodada["price"]': '7'}, criados
            assert criados['produto.cpu']['params'] == ('last(/vps-77/docker.container_stats.cpu_pct_usage["/Price-Web"]) + '
                                                        'last(/vps-77/docker.container_stats.cpu_pct_usage["/price-api-1"])')
            # produto da 77 sem container: erro e código 1, sem calculados; o sinal de vida vai
            hosts.append({'hostid': '9', 'host': '2d-minio'})
            nomes[:] = ['portainer']
            criados.clear()
            err = io.StringIO()
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
                assert rodar('minio') == 1
            assert 'minio: nenhum container com minio no nome' in err.getvalue(), err.getvalue()
            assert set(criados) == {'app.log.erros', 'app.log.rodada["minio"]'}, criados
        # extra com 'site' (módulo falso no lugar de uso.py): recebe só as linhas do site e o nome do produto
        import types
        uso_real, recebidas = sys.modules.get('uso'), []
        falso = types.ModuleType('uso')
        falso.processar = lambda linhas, ms: (recebidas.extend(l[3] for l in linhas), ([], 'uso'))[1]
        falso.garantir_itens = lambda chaves: {}
        sys.modules['uso'] = falso
        hosts[:] = [{'hostid': '1', 'host': 'vps-187'}, {'hostid': '3', 'host': '2d-pregao'}]
        try:
            with tempfile.TemporaryDirectory() as d:
                PASTA = d
                open(os.path.join(d, 'zabbix-token.txt'), 'w').write('x')
                with contextlib.redirect_stdout(io.StringIO()):
                    assert rodar('pregao') == 0
            assert recebidas == ['falha em pregao-frontend'] and falso.produto == 'pregao', recebidas
            assert criados['app.log["pregao-watcher"]']['hostid'] == '1'
        finally:
            if uso_real is None:
                sys.modules.pop('uso', None)
            else:
                sys.modules['uso'] = uso_real
        assert formula('docker.container_stats.cpu_pct_usage', PRODUTOS['apura']['containers']) == (
            'last(/vps-187/docker.container_stats.cpu_pct_usage["/apura-backend"]) + '
            'last(/vps-187/docker.container_stats.cpu_pct_usage["/apura-frontend"]) + '
            'last(/vps-187/docker.container_stats.cpu_pct_usage["/apura-worker"])')
        assert all(p.get('host') for p in PRODUTOS.values())
    finally:
        PASTA, DW, zabbix, subprocess = pasta_real, dw_real, zabbix_real, sub_real
        lens.processar, lens.garantir_itens = processar_real, garantir_real
        srv.close()
        if fcntl_real is None:
            sys.modules.pop('fcntl', None)
        else:
            sys.modules['fcntl'] = fcntl_real
    print('ok')


if __name__ == '__main__':
    if len(sys.argv) < 2 or (sys.argv[1] not in PRODUTOS and sys.argv[1] != '--teste'):
        print(f'uso: coletor.py <{"|".join(PRODUTOS)}> | --teste', file=sys.stderr)
        sys.exit(64)
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    if sys.argv[1] == '--teste':
        teste()
    else:
        sys.exit(rodar(sys.argv[1]))
