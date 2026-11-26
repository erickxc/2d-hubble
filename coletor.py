#!/usr/bin/env python3
"""Coletores da VPS 187 para o Zabbix: um por produto, todos sobre o mesmo motor.

Uso:  python3 coletor.py <produto>       (produtos: veja PRODUTOS abaixo)
      python3 coletor.py --teste          (testa a lógica, sem Docker nem Zabbix)

Cada produto tem a sua lista de containers, a sua frequência (no cron), o seu estado, a sua trava e o seu sinal de vida;
um produto com problema não afeta os outros. O que cada um faz com as linhas novas de `docker logs` (stdout e stderr):
  - logs: grava cada linha, com o horário dela, no item de texto app.log["<container>"] do host vps-187 (tabela "Logs"
    dos painéis). FILTRO guarda só as linhas que casam (ex.: só erros) e MAX_LINHAS limita o envio por rodada.
  - extra: regra própria do produto. O Lens (lens.py) transforma as linhas [metrica] e [uso] em APDEX, tempos e uso
    por cliente, como o antigo coletor-logs-docker.py.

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
    nodata(/vps-187/app.log.rodada["<produto>"],<3x a frequência>)=1.
Saída: 0 tudo certo; 1 algum container ou envio falhou (detalhe na saída de erro); 2 Zabbix indisponível.
Arquivos em $ESTADO (padrão /PRODUCAO/2d-lens-monitor): zabbix-token.txt (lido), estado-<produto>.json,
pendentes-<produto>.json, coletor-<produto>.lock. Só biblioteca padrão do Python 3 (3.8+) e o comando docker.
"""
import json, os, re, subprocess, sys, time, urllib.request
from datetime import datetime, timedelta, timezone

ZABBIX = os.environ.get('ZABBIX_URL', 'http://127.0.0.1:8080/api_jsonrpc.php')
PASTA = os.environ.get('ESTADO', '/PRODUCAO/2d-lens-monitor')
HOST = 'vps-187'
ERROS = r'error|erro|exception|traceback|fatal|critical|panic|failed|falha'

# Por produto: containers, frequência (só documentação: quem manda é o cron), se grava as linhas (logs), FILTRO,
# MAX_LINHAS por container e rodada, e a regra extra (módulo com processar/estado_inicial).
PRODUTOS = {
    'lens':         {'containers': ['2d-lens'], 'cron': '*/2', 'logs': False, 'extra': 'lens'},
    'apura':        {'containers': ['apura-backend', 'apura-frontend', 'apura-worker'], 'cron': '*/5', 'max': 500},
    'pregao':       {'containers': ['pregao-backend', 'pregao-frontend', 'pregao-watcher'], 'cron': '*/5', 'max': 500},
    'baixar-xml':   {'containers': ['baixar-xml', 'baixar-xml-automacao-pendentes', 'baixar-xml-automacao-solicitados'],
                     'cron': '*/15', 'max': 1000},
    'hub':          {'containers': ['2d-hub-api-1', '2d-hub-postgres-1'], 'cron': '*/30', 'filtro': ERROS},
    'alcance':      {'containers': ['alcance-app'], 'cron': '*/30', 'filtro': ERROS},
    'harmonizacao': {'containers': ['harmonizacao-web'], 'cron': '*/30', 'filtro': ERROS},
    'opti-web':     {'containers': ['opti-web'], 'cron': '*/30', 'filtro': ERROS},
}
MAX_LINHAS = 200                     # padrão por container e rodada (o produto pode trocar com 'max')
LIDAS = 5000                         # teto de linhas lidas do docker por container e rodada (protege a memória)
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


def para_enviar(linhas, filtro, maximo):
    """Linhas que vão para app.log[...]: as que casam com o filtro, as `maximo` mais recentes. -> (linhas, descartadas)"""
    if filtro:
        linhas = [l for l in linhas if filtro.search(l[3])]
    return linhas[-maximo:], max(0, len(linhas) - maximo)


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
                                              'description': 'Enviado por coletor.py (repositório observabilidade-2d)'})['itemids'][0]
    return itens[chave]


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
    try:
        hostid = zabbix('host.get', {'filter': {'host': HOST}, 'output': ['hostid']}, )[0]['hostid']
        itens = {i['key_']: i['itemid'] for i in zabbix('item.get', {'hostids': hostid, 'search': {'key_': 'app.log'},
                                                                     'output': ['itemid', 'key_']})}
    except Exception as e:   # Zabbix fora do ar ou token recusado: nada é lido, o estado fica como está
        print(f'{agora_txt()} {nome}: Zabbix indisponível ({ZABBIX}): {e}', file=sys.stderr)
        return 2
    filtro = re.compile(cfg['filtro'], re.I) if cfg.get('filtro') else None
    maximo = cfg.get('max', MAX_LINHAS)
    agora = datetime.now(timezone.utc)
    falhas, valores, resumo = 0, [], []

    # 1. Lê as linhas novas de cada container e monta os valores (o estado só é gravado depois do envio)
    lidas = {}
    for c in cfg['containers']:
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
            linhas, descartadas = para_enviar(lidas[c], filtro, maximo)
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
            todas = sorted(l for c in lidas for l in lidas[c])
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
        except Exception as e:   # a regra extra falhou: não avança os containers dela, a próxima rodada relê
            falhas += 1
            print(f'{agora_txt()} {nome}: regra do produto falhou: {e}', file=sys.stderr)
            lidas = {}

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
        _, pend, e = enviar([{'itemid': iid, 'clock': int(agora.timestamp()), 'value': str(enviados)}])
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
    # desempate no último nanossegundo do segundo: passa para o segundo seguinte
    assert horarios_unicos(novas('2026-11-24T12:00:00.999999999Z a\n', '2026-11-24T12:00:00.999999999Z b\n', '')) == \
        [(1795521600, 999999999), (1795521601, 0)]
    # sem o arquivo do token a rodada sai com 2 (Zabbix indisponível), sem erro solto
    global PASTA
    pasta_real, fcntl_real = PASTA, sys.modules.get('fcntl')
    sys.modules['fcntl'] = type('F', (), {'LOCK_EX': 2, 'LOCK_NB': 4, 'flock': staticmethod(lambda *a: None)})
    try:
        with tempfile.TemporaryDirectory() as d:
            PASTA = d
            assert rodar('hub') == 2
    finally:
        PASTA = pasta_real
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
