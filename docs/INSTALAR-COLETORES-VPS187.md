# Instalar os coletores de log na VPS 187

> Substituído por [ADMIN-VPS187.md](ADMIN-VPS187.md) (02/12/2026).

Prompt para o admin da VPS 187 rodar no Claude Code dele, na própria VPS. As decisões já estão tomadas: execute os
passos em ordem, sem pedir confirmação. No fim, informe em poucas linhas **só o que não deu certo e por quê**.

---

## Contexto

O repositório `github.com/erickxc/observabilidade-2d` tem um coletor por produto (`coletor.py <produto>`). Cada um lê
o `docker logs` dos containers do produto e envia ao Zabbix desta VPS (`http://127.0.0.1:8080/api_jsonrpc.php`). O
coletor do Lens (`coletor.py lens`) **substitui** o antigo `coletor-logs-docker.py` do repositório do Lens, com a mesma
regra de métricas, e continua de onde o antigo parou, sem reenviar nada.

## Não tocar

- Containers de produto e do Zabbix: não parar, não reiniciar, não recriar.
- Repositório do Lens (`/PRODUCAO/2d-lens`): não alterar nem apagar arquivos (o coletor antigo fica lá, só sai do cron).
- Configuração do Zabbix (hosts, templates, gatilhos existentes): não alterar, exceto criar os gatilhos do passo 7.
- `/PRODUCAO/2d-lens-monitor/ultimo.txt` e `zabbix-token.txt`: não apagar nem editar.
- Não rodar o coletor antigo e o novo do Lens ao mesmo tempo (as métricas iriam em dobro).

---

## 1. Baixar o repositório

```sh
git clone https://github.com/erickxc/observabilidade-2d.git /PRODUCAO/observabilidade-2d   # se já existir: cd ... && git pull
```

O repositório é privado: se o clone pedir login, use um token pessoal do GitHub com leitura. Sem acesso, pare e reporte.

## 2. Testar a lógica

```sh
python3 --version                                          # precisa ser 3.8 ou maior
python3 /PRODUCAO/observabilidade-2d/coletor.py --teste    # precisa imprimir: ok
```

Se não imprimir `ok`, pare e reporte a saída.

## 3. Conferir o que o coletor vai usar

```sh
ls -l /PRODUCAO/2d-lens-monitor/zabbix-token.txt /PRODUCAO/2d-lens-monitor/ultimo.txt
docker ps --format '{{.Names}}' | sort
```

- `zabbix-token.txt` precisa existir (é o mesmo do coletor antigo). Se não existir, pare e reporte.
- Containers esperados: `2d-lens`, `apura-backend`, `apura-frontend`, `apura-worker`, `pregao-backend`,
  `pregao-frontend`, `pregao-watcher`, `baixar-xml`, `baixar-xml-automacao-pendentes`,
  `baixar-xml-automacao-solicitados`, `2d-hub-api-1`, `2d-hub-postgres-1`, `alcance-app`, `harmonizacao-web`,
  `opti-web`. Se algum não existir com esse nome, siga assim mesmo e anote para o relatório o nome real.
- O usuário que vai rodar o cron precisa conseguir rodar `docker logs` sem `sudo` (grupo `docker`).

## 4. Tirar o coletor antigo do Lens do cron

```sh
crontab -l > /PRODUCAO/2d-lens-monitor/crontab-antes-$(date +%F).txt   # cópia do cron atual
crontab -l | grep -v 'coletor-logs-docker.py' | crontab -
crontab -l | grep -c 'coletor-logs-docker.py'                           # precisa dar 0
```

Se o coletor antigo estiver em outro usuário ou em `/etc/cron.d`, remova de lá (com cópia antes). Espere 2 minutos e
confira que ele não está rodando: `pgrep -af coletor-logs-docker.py` não pode mostrar nada.

## 5. Rodar cada produto na mão, duas vezes

```sh
cd /PRODUCAO/observabilidade-2d
for p in lens apura pregao baixar-xml hub alcance harmonizacao opti-web; do python3 coletor.py $p; echo "$p: código $?"; done
sleep 60
for p in lens apura pregao baixar-xml hub alcance harmonizacao opti-web; do python3 coletor.py $p; echo "$p: código $?"; done
```

- Na **primeira** volta é normal aparecer "valor(es) para reenviar: Item is not in configuration cache" (itens criados
  agora).
- Na **segunda** volta, todos devem dar `código 0`.
- `código 2` (Zabbix indisponível ou token recusado) ou erro "No permissions" ao criar item: pare, **volte o coletor
  antigo para o cron** (`crontab /PRODUCAO/2d-lens-monitor/crontab-antes-*.txt`) e reporte a mensagem.
- `código 1` só num produto (ex.: container com outro nome): siga com os outros e anote.

## 6. Colocar no cron

No `crontab -e` do mesmo usuário, acrescentar:

```sh
*/2  * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py lens         >> /PRODUCAO/2d-lens-monitor/coletor-lens.log 2>&1
*/5  * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py apura        >> /PRODUCAO/2d-lens-monitor/coletor-apura.log 2>&1
*/5  * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py pregao       >> /PRODUCAO/2d-lens-monitor/coletor-pregao.log 2>&1
*/15 * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py baixar-xml   >> /PRODUCAO/2d-lens-monitor/coletor-baixar-xml.log 2>&1
*/30 * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py hub          >> /PRODUCAO/2d-lens-monitor/coletor-hub.log 2>&1
*/30 * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py alcance      >> /PRODUCAO/2d-lens-monitor/coletor-alcance.log 2>&1
*/30 * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py harmonizacao >> /PRODUCAO/2d-lens-monitor/coletor-harmonizacao.log 2>&1
*/30 * * * * cd /PRODUCAO/observabilidade-2d && python3 coletor.py opti-web     >> /PRODUCAO/2d-lens-monitor/coletor-opti-web.log 2>&1
```

Produto que deu `código 1` por container inexistente: deixe a linha mesmo assim (os outros containers dele seguem
coletando) e anote no relatório.

## 7. Gatilhos de "coletor parado"

No Zabbix (Dados coletados → Hosts → `vps-187` → Gatilhos → Criar gatilho), gravidade **Média**, um por produto:

| Nome | Expressão |
|---|---|
| Coletor lens parado | `nodata(/vps-187/app.log.rodada["lens"],6m)=1` |
| Coletor apura parado | `nodata(/vps-187/app.log.rodada["apura"],15m)=1` |
| Coletor pregao parado | `nodata(/vps-187/app.log.rodada["pregao"],15m)=1` |
| Coletor baixar-xml parado | `nodata(/vps-187/app.log.rodada["baixar-xml"],45m)=1` |
| Coletor hub parado | `nodata(/vps-187/app.log.rodada["hub"],90m)=1` |
| Coletor alcance parado | `nodata(/vps-187/app.log.rodada["alcance"],90m)=1` |
| Coletor harmonizacao parado | `nodata(/vps-187/app.log.rodada["harmonizacao"],90m)=1` |
| Coletor opti-web parado | `nodata(/vps-187/app.log.rodada["opti-web"],90m)=1` |

O gatilho antigo do Lens ("Coletor de logs do Lens parado") fica como está.

## 8. Conferir depois de 10 minutos

- `tail -5 /PRODUCAO/2d-lens-monitor/coletor-*.log`: sem erro repetido.
- No Zabbix, Monitoramento → Dados recentes, host `vps-187`, busca `app.log`: os itens `app.log["<container>"]` e
  `app.log.rodada["<produto>"]` recebendo valores.
- Painel 2D Lens: o APDEX continua chegando (prova de que o coletor novo do Lens assumiu).
- Nenhum gatilho "Coletor … parado" ativo.

---

## Relatório

Mandar ao Erick, em poucas linhas: se ficou instalado e **só o que não deu certo e por quê** (inclusive containers com
nome diferente). Não mandar o token.
