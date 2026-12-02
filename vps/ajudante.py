#!/usr/bin/env python3
"""Ajudante dos scripts vps/instalar-187.sh e vps/instalar-77.sh: o que é mais seguro fazer em Python do que em shell.

Fala com a API do Zabbix pelo mesmo caminho do coletor.py (ZABBIX_URL; token em $ESTADO/zabbix-token.txt).

  python3 ajudante.py senha <host> [banco]   lê a senha da entrada (nunca da linha de comando, que aparece no `ps`) e
                                             grava {$PG.PASSWORD} como texto secreto; com [banco], grava {$PG.DATABASE}
  python3 ajudante.py existe <host>          confere token, endereço da API e que o host existe
  python3 ajudante.py ativar <host>          ativa o host
  python3 ajudante.py ping <host> <seg>      espera até <seg> segundos o pgsql.ping do host dar 1; mostra o erro se não
  python3 ajudante.py agente <host> <seg>    espera até <seg> segundos a interface do agente do host ficar disponível
  python3 ajudante.py override <config.json> <serviço agente> <serviço web> <rede do banco ou -> <pasta da marca>
                                             monta o arquivo extra do compose do Zabbix (ver override())
  python3 ajudante.py --teste                testa o override() sem Docker nem Zabbix
Saída: 0 ok; 1 não deu certo (motivo na tela).
"""
import json, os, sys, time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import coletor  # noqa: E402  (zabbix(), ZABBIX_URL e a pasta do token)

MARCA = {  # onde o container web do Zabbix lê cada parte da marca
    'brand.conf.php': '/usr/share/zabbix/local/conf/brand.conf.php',
    '': '/usr/share/zabbix/rebranding',
    'tema-2d.css': '/usr/share/zabbix/assets/styles/dark-theme.css',
}
REDE = 'hubble-banco-2d-hub'   # nome da rede do banco do 2D Hub dentro do arquivo extra


def override(config, agente, web, rede, marca):
    """Arquivo extra do compose (o Docker Compose junta com o original): o agente ganha pid do host (o template Linux passa
    a ver os processos da máquina) e a rede do banco do 2D Hub; o web passa a montar a marca do 2d-hubble. O original
    não é editado. Redes: as que o agente já tem são repetidas, porque um serviço sem `networks:` no arquivo original
    está só na `default`, e uma lista nova no extra a substituiria. Volumes: o Compose junta pelo caminho de destino,
    então só as três montagens da marca trocam."""
    servicos = config['services']
    if agente not in servicos or web not in servicos:
        raise ValueError(f'serviços não encontrados no compose: {agente}, {web}')
    redes = list((servicos[agente].get('networks') or {'default': None}).keys())
    novo = {'services': {agente: {'pid': 'host'}, web: {'volumes': [
        f"{marca.rstrip('/')}/{arq}:{destino}:ro".replace('/:', ':') for arq, destino in MARCA.items()]}}}
    externas = {}
    if rede != '-':
        ja = {(config.get('networks') or {}).get(k, {}).get('name') or k for k in redes}
        if rede not in ja:
            redes.append(REDE)
            externas[REDE] = {'external': True, 'name': rede}
    novo['services'][agente]['networks'] = {k: None for k in redes}
    if externas:
        novo['networks'] = externas
    return novo


def host(nome):
    h = coletor.zabbix('host.get', {'filter': {'host': [nome]}, 'output': ['hostid', 'status'],
                                    'selectInterfaces': ['available', 'error']})
    if not h:
        raise RuntimeError(f'host {nome} não existe no Zabbix')
    return h[0]


def macro(hostid, nome, valor, secreta):
    m = coletor.zabbix('usermacro.get', {'hostids': [hostid], 'filter': {'macro': nome}, 'output': ['hostmacroid']})
    dados = {'value': valor, 'type': 1 if secreta else 0}
    if m:
        coletor.zabbix('usermacro.update', {'hostmacroid': m[0]['hostmacroid'], **dados})
    else:
        coletor.zabbix('usermacro.create', {'hostid': hostid, 'macro': nome, **dados})


def esperar(teste, segundos):
    fim = time.time() + segundos
    while True:
        ok, motivo = teste()
        if ok or time.time() >= fim:
            return ok, motivo
        time.sleep(15)


def main(args):
    if args[:1] == ['--teste']:
        return teste()
    if args[:1] == ['override']:
        _, arq, agente, web, rede, marca = args
        with open(arq, encoding='utf-8') as f:
            print(json.dumps(override(json.load(f), agente, web, rede, marca), indent=2, ensure_ascii=False))
        return 0
    with open(os.path.join(coletor.PASTA, 'zabbix-token.txt'), encoding='utf-8') as f:
        coletor.TOKEN = f.read().strip()
    cmd, nome = args[0], args[1]
    h = host(nome)
    if cmd == 'existe':   # também confere o token e o endereço da API
        print(f'{nome}: existe no Zabbix (token aceito)')
    elif cmd == 'senha':
        senha = sys.stdin.read().strip()
        if len(senha) < 20:
            raise RuntimeError('senha vazia ou curta demais na entrada')
        macro(h['hostid'], '{$PG.PASSWORD}', senha, True)
        if len(args) > 2:
            macro(h['hostid'], '{$PG.DATABASE}', args[2], False)
        print(f'{nome}: senha gravada no Zabbix (texto secreto)')
    elif cmd == 'ativar':
        if h['status'] != '0':
            coletor.zabbix('host.update', {'hostid': h['hostid'], 'status': 0})
        print(f'{nome}: ativo')
    elif cmd == 'ping':
        def pg():
            i = coletor.zabbix('item.get', {'hostids': [h['hostid']], 'search': {'key_': 'pgsql.ping['}, 'startSearch': True,
                                            'output': ['lastvalue', 'lastclock', 'error', 'state']})
            if not i:
                return False, 'item pgsql.ping ainda não existe'
            return i[0]['lastvalue'] == '1' and i[0]['lastclock'] != '0', i[0]['error'] or f"último valor: {i[0]['lastvalue']}"
        ok, motivo = esperar(pg, int(args[2]))
        print(f'{nome}: banco respondendo (Ping = 1)' if ok else f'{nome}: Ping não deu 1: {motivo}')
        return 0 if ok else 1
    elif cmd == 'agente':
        def ag():
            i = host(nome)['interfaces']
            return bool(i) and i[0]['available'] == '1', (i[0]['error'] if i else 'sem interface') or 'ainda não verificado'
        ok, motivo = esperar(ag, int(args[2]))
        print(f'{nome}: agente respondendo' if ok else f'{nome}: agente não respondeu: {motivo}')
        return 0 if ok else 1
    else:
        raise RuntimeError(f'comando desconhecido: {cmd}')
    return 0


def teste():
    base = {'services': {'zabbix-agent': {'image': 'a', 'networks': {'default': None}},
                         'zabbix-web': {'volumes': [{'source': '/x/marca', 'target': '/usr/share/zabbix/rebranding'}]}}}
    o = override(base, 'zabbix-agent', 'zabbix-web', '2d-hub_default', '/PRODUCAO/2d-hubble/marca')
    assert o['services']['zabbix-agent']['pid'] == 'host'
    assert list(o['services']['zabbix-agent']['networks']) == ['default', REDE]
    assert o['networks'][REDE] == {'external': True, 'name': '2d-hub_default'}
    assert '/PRODUCAO/2d-hubble/marca:/usr/share/zabbix/rebranding:ro' in o['services']['zabbix-web']['volumes']
    assert '/PRODUCAO/2d-hubble/marca/brand.conf.php:/usr/share/zabbix/local/conf/brand.conf.php:ro' in o['services']['zabbix-web']['volumes']
    # serviço sem networks no original: continua na default
    o = override({'services': {'a': {}, 'w': {}}}, 'a', 'w', 'r', '/m/')
    assert list(o['services']['a']['networks']) == ['default', REDE]
    # o agente já está na rede do banco (com nome próprio no compose): não acrescenta
    o = override({'services': {'a': {'networks': {'hub': None}}, 'w': {}}, 'networks': {'hub': {'name': 'r'}}}, 'a', 'w', 'r', '/m')
    assert list(o['services']['a']['networks']) == ['hub'] and 'networks' not in o
    # sem banco (plugin ausente): só pid e marca
    o = override(base, 'zabbix-agent', 'zabbix-web', '-', '/m')
    assert list(o['services']['zabbix-agent']['networks']) == ['default'] and 'networks' not in o
    try:
        override(base, 'outro', 'zabbix-web', '-', '/m')
        raise AssertionError('devia recusar serviço inexistente')
    except ValueError:
        pass
    print('ok')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception as e:  # mensagem curta para o relatório do instalar-*.sh
        print(f'erro: {e}', file=sys.stderr)
        sys.exit(1)
