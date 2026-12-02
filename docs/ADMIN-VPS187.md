# VPS 187: coletores, métricas da máquina, bancos, gatilhos e sondas

Prompt para o admin da VPS 187 rodar no Claude Code dele, na própria VPS (02/12/2026). Substitui o
[INSTALAR-COLETORES-VPS187.md](INSTALAR-COLETORES-VPS187.md). As decisões já estão tomadas: execute os passos em ordem,
sem pedir confirmação. Um passo que falhar não impede os outros: anote e siga. No fim, informe em poucas linhas **só o
que não deu certo e por quê**.

---

## Contexto

- O repositório `github.com/erickxc/2d-hubble` (em `/PRODUCAO/2d-hubble`) tem um coletor por
  produto (`coletor.py <produto>`). Cada um lê o `docker logs` dos containers do produto e envia ao Zabbix desta VPS
  (`http://127.0.0.1:8080/api_jsonrpc.php`) com o token de `/PRODUCAO/2d-lens-monitor/zabbix-token.txt`.
- O que muda desde a instalação anterior:
  - **Baixar XML e Virada saem do monitoramento**: sem coletor, sem gatilho, sem sonda, sem itens de container.
  - **Evolution** entra só com logs (coletor `evolution`, a cada 30 min). O banco do Evolution (`evolution-2d-postgres-1`)
    **não** é monitorado.
  - **Harmonização** passa a rodar a cada 5 min (mede uso, como o Pregão).
  - Cada rodada agora grava também no host do produto (`2d-apura`, `2d-pregao`…): `app.log.erros` (quantas linhas de erro),
    `app.log.erro` (as linhas), `produto.cpu` e `produto.memoria` (soma dos containers). O Painel 2D HUBBLE usa esses
    itens no navegador de produtos.
  - Métricas da máquina inteira passam a vir do template oficial **Linux by Zabbix agent**, e dois bancos (`2d-hub-postgres-1`
    e `zabbix-2d-postgres-1`) do template **PostgreSQL by Zabbix agent 2**.
- O agente do Zabbix desta VPS é o **agent2** no container `zabbix-2d-zabbix-agent-1`, com a raiz do host montada em
  `/hostfs`. O servidor fala com ele pelo nome DNS `zabbix-agent`, porta 10050 (modo passivo).
- Zabbix na web: `http://187.77.56.125:6710`. Os menus abaixo são os do Zabbix 7.0 em português.

## Não tocar

- Containers de produto: não parar, não reiniciar, não recriar. Dos containers do Zabbix, só o do **agente** é recriado
  (passo 5) e o do **servidor** só se a porta 10051 precisar ser publicada (ver [ADMIN-VPS77.md](ADMIN-VPS77.md), passo 2).
- Repositório do Lens (`/PRODUCAO/2d-lens`): não alterar nem apagar arquivos.
- `/PRODUCAO/2d-lens-monitor/zabbix-token.txt`, `ultimo.txt` e os `estado-*.json`: não apagar nem editar.
- Banco do Evolution (`evolution-2d-postgres-1`): não criar usuário nem ligar ao agente.
- Senhas: geradas na hora (passo 6), coladas só na macro secreta do Zabbix. Não gravar em arquivo, não mandar no relatório.

---

## 1. Atualizar o repositório e testar a lógica

O repositório mudou de nome em 02/12/2026: `observabilidade-2d` virou `2d-hubble` (no GitHub e na pasta). Na primeira
vez, mova a pasta e troque o endereço; o cron do passo 2 já usa o caminho novo, e o estado dos coletores fica em
`/PRODUCAO/2d-lens-monitor`, que não muda (nada se perde nem se repete):

```sh
[ -d /PRODUCAO/observabilidade-2d ] && mv /PRODUCAO/observabilidade-2d /PRODUCAO/2d-hubble
cd /PRODUCAO/2d-hubble && git remote set-url origin https://github.com/erickxc/2d-hubble.git && git pull
python3 coletor.py --teste        # precisa imprimir: ok
```

Faça o passo 2 logo em seguida: até lá, as linhas antigas do cron apontam para uma pasta que não existe mais.

Se não imprimir `ok`, pare e reporte a saída: os passos 2 e 3 dependem do coletor novo.

## 2. Cron: tirar Baixar XML, Harmonização a cada 5 min, Evolution a cada 30 min

Troca o bloco inteiro dos coletores pelo bloco final (assim não sobra linha velha):

```sh
crontab -l > /PRODUCAO/2d-lens-monitor/crontab-antes-$(date +%F-%H%M).txt      # cópia do cron atual
{ crontab -l | grep -v 'coletor.py'; cat <<'EOF'
*/2  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py lens         >> /PRODUCAO/2d-lens-monitor/coletor-lens.log 2>&1
*/5  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py apura        >> /PRODUCAO/2d-lens-monitor/coletor-apura.log 2>&1
*/5  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py pregao       >> /PRODUCAO/2d-lens-monitor/coletor-pregao.log 2>&1
*/5  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py harmonizacao >> /PRODUCAO/2d-lens-monitor/coletor-harmonizacao.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py hub          >> /PRODUCAO/2d-lens-monitor/coletor-hub.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py alcance      >> /PRODUCAO/2d-lens-monitor/coletor-alcance.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py opti-web     >> /PRODUCAO/2d-lens-monitor/coletor-opti-web.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py evolution    >> /PRODUCAO/2d-lens-monitor/coletor-evolution.log 2>&1
EOF
} | crontab -
crontab -l | grep -c 'coletor.py'              # precisa dar 8
crontab -l | grep -c -e baixar -e virada       # precisa dar 0
crontab -l | grep -c 'coletor-logs-docker.py'  # precisa dar 0 (o coletor antigo do Lens não pode voltar)
```

- `grep -v 'coletor.py'` tira só as linhas dos coletores; o resto do cron fica igual. Confira com `diff` entre a cópia e
  `crontab -l` se quiser ver a diferença.
- Se Baixar XML ou Virada tiverem outra linha de cron (outro script, outro usuário, `/etc/cron.d`) que só sirva ao
  monitoramento, tire também (com cópia antes). Linha que roda o **produto** em si não é monitoramento: não mexa.

## 3. Rodar cada produto na mão, duas vezes

```sh
cd /PRODUCAO/2d-hubble
for p in lens apura pregao harmonizacao hub alcance opti-web evolution; do python3 coletor.py $p; echo "$p: código $?"; done
sleep 60
for p in lens apura pregao harmonizacao hub alcance opti-web evolution; do python3 coletor.py $p; echo "$p: código $?"; done
```

- Na **primeira** volta é normal aparecer "valor(es) para reenviar: Item is not in configuration cache": os itens
  novos acabaram de ser criados e o Zabbix leva alguns segundos para aceitá-los. A segunda volta reenvia.
- Na **segunda** volta, todos devem dar `código 0`.
- `código 2` (Zabbix indisponível ou token recusado): pare este passo e reporte a mensagem.
- `código 1` num produto (container com outro nome, item recusado): siga e anote a linha de erro.
- "host 2d-… não existe no Zabbix": anote; os logs do produto seguem, só erros/CPU/memória do produto ficam de fora.

Itens novos que devem aparecer em **Monitoramento → Dados recentes** depois da segunda volta:

| Host | Itens |
|---|---|
| `2d-lens`, `2d-apura`, `2d-pregao`, `2d-harmonizacao`, `2d-2d-hub`, `2d-alcance`, `2d-opti-web-187`, `2d-evolution-2d` | `app.log.erros` (número, inclusive 0), `app.log.erro` (texto; só tem valor se houve erro), `produto.cpu` e `produto.memoria` (calculados, 1 min depois) |
| `vps-187` | `dw.conexao` (1 = a 187 alcança o banco DW da 77), `app.log.rodada["evolution"]`, `app.log["evolution-2d-evolution-1"]`, `app.log["evolution-2d-redis-1"]` |
| `2d-pregao` e `2d-harmonizacao` | itens `uso.*` (uso por cliente/usuário) |

`produto.cpu` e `produto.memoria` "não suportado" num produto: o container dele não foi descoberto pelo Docker do
`vps-187` (nome diferente). Anote o produto.

## 4. Template "2D · VPS": tirar as três chaves que o template Linux já traz

O template **2D · VPS** tem três itens próprios com as mesmas chaves do template oficial Linux:
`system.cpu.util` ("CPU em uso"), `system.cpu.load[all,avg5]` ("Carga média (5 min)") e
`vm.memory.size[pavailable]` ("Memória disponível"). O Zabbix **recusa** vincular dois templates com a mesma chave
no mesmo host, então os três saem do 2D · VPS antes do passo 5 (o Linux traz os três de volta, com o mesmo histórico de
chave, e mais: memória, swap, disco, processos).

Em **Coleta de dados → Templates → 2D · VPS**:

1. **Gatilhos**: apagar "CPU acima de 90% há 15 min na {HOST.NAME}" e "Memória disponível abaixo de 10% há 10 min na
   {HOST.NAME}" (o Linux tem os equivalentes: "High CPU utilization" e "Lack of available memory").
2. **Itens**: apagar `system.cpu.util`, `system.cpu.load[all,avg5]` e `vm.memory.size[pavailable]`.
   Os dois de disco (`vfs.fs.size[/hostfs,pused]` e `vfs.fs.size[/hostfs,free]`) e os gatilhos de disco **ficam**.

Isso vale para o `vps-187` e para o futuro `vps-77` (os dois usam o 2D · VPS). Os painéis "Performance VPS 2D" e
"2D · Projetos" perdem os cartões de CPU/carga/memória até o Erick regenerá-los (ele roda os scripts dos painéis; não é
trabalho deste passo).

## 5. Métricas da máquina inteira no `vps-187`

### 5.1 Vincular o template

**Coleta de dados → Hosts → vps-187 → Templates → Vincular novo template**: `Linux by Zabbix agent` (o passivo; o
agente desta VPS é passivo). Atualizar.

Se o Zabbix recusar por chave repetida, o passo 4 ficou incompleto: o erro diz qual chave; apague-a do 2D · VPS e repita.

### 5.2 Por que o agente num container precisa de ajuste

O agent2 roda num container, mas boa parte do que o Linux mede já é da máquina:

| O que | De onde vem | No container |
|---|---|---|
| CPU, carga, memória, swap, uptime, discos (I/O) | `/proc/stat`, `/proc/loadavg`, `/proc/meminfo`, `/proc/diskstats` | **já é do host** (o kernel é o mesmo) |
| Processos (`proc.num`) | `/proc/<pid>` | só os do container → precisa `pid: host` |
| Sistemas de arquivos (descoberta) | `/proc/mounts` | os do container; a raiz do host está em `/hostfs` → filtrar só `/hostfs` |
| Interfaces de rede | `/proc/net/dev` | a placa do container, não a do host → desligar a descoberta |
| Nome do SO, versão | `/etc/os-release`, `uname` | do container (só informativo) |

Não use `network_mode: host` no agente: o servidor acha o agente pelo nome `zabbix-agent` na rede do compose, e isso
deixa de funcionar com a rede do host.

### 5.3 `pid: host` no agente

```sh
docker inspect zabbix-2d-zabbix-agent-1 --format '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}  serviço: {{ index .Config.Labels "com.docker.compose.service" }}'
```

No `docker-compose.yml` (ou `compose.yaml`) dessa pasta, no serviço do agente (o nome que o comando mostrou), acrescente
`pid: "host"` (mesma indentação de `image:`). Guarde uma cópia antes (`cp docker-compose.yml docker-compose.yml.antes-$(date +%F)`).
A rede que o passo 6.2 pede também entra neste mesmo arquivo; faça os dois e recrie o agente uma vez só, no fim do 6.2.

### 5.4 Macros e regra de rede no `vps-187`

**Coleta de dados → Hosts → vps-187 → Macros (do host)**:

| Macro | Valor | Por quê |
|---|---|---|
| `{$VFS.FS.FSNAME.MATCHES}` | `^/hostfs$` | a descoberta de discos fica só com a raiz do host |

**Coleta de dados → Hosts → vps-187 → Descoberta**: desativar **Network interface discovery** (`net.if.discovery`):
dentro do container ela só veria a placa virtual dele. O tráfego por container continua vindo do Docker.

## 6. Bancos PostgreSQL: `2d-hub-postgres-1` e `zabbix-2d-postgres-1`

O template **PostgreSQL by Zabbix agent 2** lê o banco a partir do agente: conexões, tamanho, cache, bloqueios,
replicação, consultas lentas. Cada banco vira um host próprio no Zabbix (assim os itens `pgsql.*` dos dois não colidem).
**O banco do Evolution fica de fora.**

### 6.1 Usuário `zbx_monitor` em cada banco

O agente precisa do plugin de PostgreSQL. Confira:

```sh
docker exec zabbix-2d-zabbix-agent-1 ls /usr/sbin/zabbix-agent2-plugin/ 2>/dev/null    # precisa listar ...postgresql
```

Sem o plugin, pule o passo 6 inteiro e reporte (a imagem do agente teria de ser trocada pela `zabbix/zabbix-agent2` 7.0).

Crie o usuário só-leitura de monitoramento. A senha é gerada na hora, aparece **uma vez** na tela e vai direto para a
macro secreta do 6.3. O comando pode ser repetido: se o usuário já existir, só troca a senha.

```sh
for C in 2d-hub-postgres-1 zabbix-2d-postgres-1; do
  PW=$(openssl rand -hex 20)
  docker exec -i "$C" sh -c 'psql -v ON_ERROR_STOP=1 -U "${POSTGRES_USER:-postgres}" -d postgres' <<SQL
SELECT 'CREATE ROLE zbx_monitor LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'zbx_monitor')\gexec
ALTER ROLE zbx_monitor LOGIN PASSWORD '$PW';
GRANT pg_monitor TO zbx_monitor;
SQL
  echo "$C  ->  senha do zbx_monitor: $PW"
done
unset PW
```

- `pg_monitor` é o papel do próprio PostgreSQL para monitoramento: lê estatísticas, não lê nem altera dados.
- Anote as duas senhas só até colá-las no 6.3; depois limpe a tela (`clear`). Não grave em arquivo.
- Erro "database postgres does not exist": troque `-d postgres` pelo banco que existir (`docker exec <C> psql -U ... -l`).

### 6.2 Pôr o agente na rede de cada banco

O agente só alcança o banco se estiver na mesma rede Docker que ele.

```sh
for C in 2d-hub-postgres-1 zabbix-2d-postgres-1; do
  echo "$C: $(docker inspect "$C" --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}')"
done
docker inspect zabbix-2d-zabbix-agent-1 --format 'agente: {{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}'
```

Para cada rede de banco que o agente **ainda não** tem, acrescente no compose do agente (o mesmo arquivo do 5.3), para
sobreviver a uma recriação:

```yaml
services:
  <serviço do agente>:
    pid: "host"
    networks:
      - default                # a rede que o agente já usa (onde o servidor o acha como zabbix-agent)
      - <rede do 2d-hub>
networks:
  <rede do 2d-hub>:
    external: true
```

Se o serviço do agente já tem `networks:`, só acrescente as redes novas à lista dele, mantendo as que já estão. O banco
do Zabbix normalmente já está na mesma rede do agente (mesmo compose): aí não precisa nada para ele.

Recrie **só o agente** e confira:

```sh
cd <pasta do compose do Zabbix>
docker compose config -q && docker compose up -d <serviço do agente>
docker inspect zabbix-2d-zabbix-agent-1 --format '{{.HostConfig.PidMode}} | {{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}'
docker exec zabbix-2d-zabbix-agent-1 sh -c 'ls /proc | grep -c "^[0-9]"'   # centenas = vê os processos do host
```

`docker compose config -q` com erro: não suba; volte a cópia do compose e reporte.

### 6.3 Hosts dos bancos no Zabbix

**Coleta de dados → Hosts → Criar host**, um para cada banco:

| Campo | Banco do 2D Hub | Banco do Zabbix |
|---|---|---|
| Nome do host | `pg-2d-hub` | `pg-zabbix` |
| Nome visível | `Banco 2D Hub (187)` | `Banco do Zabbix (187)` |
| Grupos | `2D · VPS` | `2D · VPS` |
| Interface | Agente, DNS `zabbix-agent`, porta `10050`, conectar a **DNS** | idem |
| Template | `PostgreSQL by Zabbix agent 2` | idem |
| Macro `{$PG.CONNSTRING.AGENT2}` | `tcp://2d-hub-postgres-1:5432` | `tcp://zabbix-2d-postgres-1:5432` |
| Macro `{$PG.USER}` | `zbx_monitor` | `zbx_monitor` |
| Macro `{$PG.PASSWORD}` | a senha do 6.1, tipo **Texto secreto** | idem (a outra senha) |

Em **Monitoramento → Dados recentes**, host `pg-2d-hub` / `pg-zabbix`, o item **Ping** (`pgsql.ping`) tem de dar `1`
em até 2 minutos. `0` ou "não suportado":

- "connection refused" / "no such host": o agente não está na rede do banco (6.2).
- "password authentication failed": a macro `{$PG.PASSWORD}` não bate. Repita o 6.1 só para aquele banco e cole a nova.
- "no pg_hba.conf entry": o banco recusa conexão pela rede; reporte (não altere o `pg_hba.conf`).

## 7. Docker: imagens e containers fora do monitoramento

### 7.1 Imagens (~140 itens "não suportado")

A descoberta de imagens do Docker cria itens por imagem que ninguém usa e quase todos ficam "não suportado". Itens
descobertos só somem pela própria descoberta, então primeiro ela "perde" as imagens e apaga na hora, depois é desligada:

1. **Coleta de dados → Templates → 2D · VPS → Macros**: criar `{$DOCKER.LLD.FILTER.IMAGE.MATCHES}` = `^NENHUMA$`
   (nenhuma imagem casa).
2. **Coleta de dados → Templates → Docker by Zabbix agent 2 → Descoberta → Images discovery**: "Excluir recursos
   perdidos" = **Imediatamente**. Atualizar.
3. **Coleta de dados → Hosts → vps-187 → Descoberta → Images discovery → Executar agora**.
4. Em 2 minutos, **Coleta de dados → Hosts → vps-187 → Itens**, busca por chave `docker.image`: precisa dar **0**.
5. **Coleta de dados → Templates → 2D · VPS → Descoberta → Images discovery**: **Desativar**.

Se no 4 ainda houver itens, rode o 3 de novo e espere mais 2 minutos antes do 5 (com a regra desligada, os itens
ficam para sempre).

### 7.2 Containers do Baixar XML e da Virada

**Coleta de dados → Hosts → vps-187 → Macros (do host)**:

| Macro | Valor |
|---|---|
| `{$DOCKER.LLD.FILTER.CONTAINER.NOT_MATCHES}` | `^/?(baixar-xml\|virada)` |

Confira os nomes reais com `docker ps -a --format '{{.Names}}' | grep -i -e baixar -e virada`: se algum não começa
com `baixar-xml` ou `virada`, inclua o começo dele na lista separado por `|`. Na próxima descoberta (até 15 min) os itens
desses containers são desativados na hora e apagados em 7 dias.

## 8. Gatilhos

Todos em **Coleta de dados → Hosts → (host) → Gatilhos**.

**Já feito em 02/12/2026** (pela API, com `zabbix-alertas-e-hosts.ps1`): os itens `dw.conexao` e `app.log.erros` e os
gatilhos do **8.2** e do **8.3** (inclusive nos 8 hosts dos produtos da VPS 77) já existem; o gatilho "Coletor de logs
parado: baixar-xml" do 8.1 já foi apagado. Nesses pontos, só **confira** que estão lá; não crie de novo. Continuam com
o admin: o resto do 8.1 (Container parado do Baixar XML, Virada, itens do Baixar XML, desativar o host) e o 8.4.

### 8.1 Apagar (Baixar XML e Virada saem)

No `vps-187`, apagar:

- "Coletor de logs parado: baixar-xml"
- os três "Container parado" do `baixar-xml`, `baixar-xml-automacao-pendentes` e `baixar-xml-automacao-solicitados`
- os dois gatilhos da Virada (busque por "virada" no nome)

No `vps-187` → **Itens**, apagar os itens do coletor do Baixar XML: `app.log["baixar-xml"]`,
`app.log["baixar-xml-automacao-pendentes"]`, `app.log["baixar-xml-automacao-solicitados"]` e
`app.log.rodada["baixar-xml"]`.

**Coleta de dados → Hosts → 2d-baixar-xml**: **Desativar** o host (a sonda do site para junto). Não existe host da
Virada no Zabbix; se aparecer um, desative também.

### 8.2 Banco DW alcançável (Alta)

No `vps-187`, criar:

| Nome | Gravidade | Expressão |
|---|---|---|
| `Banco DW (77) fora do alcance da VPS 187` | **Alta** | `max(/vps-187/dw.conexao,#2)=0` |

`dw.conexao` é testado a cada 2 min (rodada do Lens). `#2` = as duas últimas medições zeradas: uma falha isolada de rede
não alerta; 4 minutos sem alcançar o banco, sim.

### 8.3 Muitos erros nos logs (Média)

Em **cada** um destes hosts, criar o gatilho com o nome `Muitos erros nos logs: {HOST.NAME}`, gravidade **Média**:

| Host | Expressão |
|---|---|
| `2d-lens` | `sum(/2d-lens/app.log.erros,30m)>=10` |
| `2d-apura` | `sum(/2d-apura/app.log.erros,30m)>=10` |
| `2d-pregao` | `sum(/2d-pregao/app.log.erros,30m)>=10` |
| `2d-2d-hub` | `sum(/2d-2d-hub/app.log.erros,30m)>=10` |
| `2d-alcance` | `sum(/2d-alcance/app.log.erros,30m)>=10` |
| `2d-harmonizacao` | `sum(/2d-harmonizacao/app.log.erros,30m)>=10` |
| `2d-opti-web-187` | `sum(/2d-opti-web-187/app.log.erros,30m)>=10` |
| `2d-evolution-2d` | `sum(/2d-evolution-2d/app.log.erros,30m)>=10` |

10 ou mais linhas de erro somadas nos últimos 30 minutos. O gatilho só pode ser criado depois que o item existe (passo 3);
"item não existe" num host: o coletor daquele produto não criou o item, anote.

### 8.4 Coletor parado (Média)

Os gatilhos "Coletor de logs parado: <produto>" no `vps-187` usam 3 vezes a frequência do cron. Ajustar e criar:

| Gatilho | Ação | Expressão |
|---|---|---|
| Coletor de logs parado: lens | fica | `nodata(/vps-187/app.log.rodada["lens"],6m)=1` |
| Coletor de logs parado: apura | fica | `nodata(/vps-187/app.log.rodada["apura"],15m)=1` |
| Coletor de logs parado: pregao | fica | `nodata(/vps-187/app.log.rodada["pregao"],15m)=1` |
| Coletor de logs parado: harmonizacao | **alterar** de 90m para 15m | `nodata(/vps-187/app.log.rodada["harmonizacao"],15m)=1` |
| Coletor de logs parado: hub | fica | `nodata(/vps-187/app.log.rodada["hub"],90m)=1` |
| Coletor de logs parado: alcance | fica | `nodata(/vps-187/app.log.rodada["alcance"],90m)=1` |
| Coletor de logs parado: opti-web | fica | `nodata(/vps-187/app.log.rodada["opti-web"],90m)=1` |
| Coletor de logs parado: evolution | **criar**, Média | `nodata(/vps-187/app.log.rodada["evolution"],90m)=1` |

O gatilho antigo do Lens no host `2d-lens` ("Coletor de logs do Lens parado") e os "Container parado" do Evolution ficam
como estão.

## 9. Sondas: texto obrigatório na página

Hoje a sonda de cada site só confere o código HTTP. Um site que devolve 200 com página de erro (proxy, "502" dentro de
um HTML, página em branco) passa como ok. A sonda passa a exigir um texto que só existe na página certa.

### 9.1 No template

**Coleta de dados → Templates → 2D · Site**:

1. **Macros**: criar `{$TEXTO}` com valor **vazio**.
2. **Cenários web → Site → Passos → Página**: "Texto obrigatório" = `{$TEXTO}`. Atualizar.

Com `{$TEXTO}` vazio o Zabbix não confere texto (comportamento atual); só os hosts que ganharem a macro passam a conferir.

### 9.2 Por host

**Coleta de dados → Hosts → (host) → Macros (do host)** → `{$TEXTO}` com o valor da tabela. O texto foi conferido na
página real em 02/12/2026; o campo é uma expressão regular, por isso nenhum valor usa `| . ( ) [ ]` nem acento.

| Host | Código esperado | `{$TEXTO}` |
|---|---|---|
| `2d-2decide` | 200 | `"ok":true` |
| `2d-alcance` | 200 | `Alcance</title>` |
| `2d-alcance-77` | 200 | `Plataforma de Alcance</title>` |
| `2d-apura` | 200 | `<title>APURA` |
| `2d-2d-hub` | 200 | `<title>2D Hub</title>` |
| `2d-pregao` | 200 | `2D Consultores</title>` |
| `2d-opti-web-187` | 200 | `Login - OptiMarco` |
| `2d-optimarco` | 200 | `Login - OptiMarco` |
| `2d-harmonizacao` | 200 | `<title>Login - Harmoniza` |
| `2d-harmonizacao-187` | 200 | `<title>Login - Harmoniza` |
| `2d-evolution-2d` | 200 | `Welcome to the Evolution API` |
| `2d-578` | 200 | `<title>578 - 2D</title>` |
| `2d-controle-bi` | 200 | `Login - Controle Att BI` |
| `2d-controle-darj` | 200 | `OptiMarco - Login` |
| `2d-controle-darj-v2` | 200 | `OptiMarco - Login` |
| `2d-price` | 200 | `2D Price - Login` |
| `2d-price-v3` | 200 | `2D Price - Login` |
| `2d-price-dashboard` | 200 | `2D Price - Login` |
| `2d-raptor` | 200 | `<title>Streamlit</title>` |
| `2d-book-tevah` | 200 | `Login - Book Fiscal` |

Sem `{$TEXTO}` (a resposta não tem corpo; o código é a prova): `2d-apura-api` (401), `2d-578-api` (404),
`2d-file-server-raptor` (401), `2d-minio` (200), `2d-2d-acessos-api` (404). `2d-lens` já confere texto nos cenários
próprios: não mexer.

**Pendentes** (não configurar agora):

- `2d-metabase`: a página não respondeu em 02/12/2026 (tempo esgotado; o Zabbix mostra o mesmo, ~26% de disponibilidade
  em 24 h). Fica sem texto até voltar; o Erick escolhe o texto depois.
- `2d-baixar-xml` e Virada: fora do monitoramento (passo 8.1).

Depois de 5 minutos, em **Monitoramento → Web**, nenhum dos hosts da tabela pode estar com "Falhou: texto obrigatório
não encontrado". Se algum estiver, abra a URL no navegador: se o site está certo e o texto mudou, apague a macro
`{$TEXTO}` desse host e anote o host no relatório.

## 9.1 Marca do Zabbix: tela de login com a logo do 2D HUBBLE

A marca do Zabbix (logos, rodapé e tema escuro da 2D) saiu do repositório do Lens e passou a ficar em
`/PRODUCAO/2d-hubble/marca`. A tela de login agora mostra a logo do 2D HUBBLE e o rodapé diz "2D HUBBLE · Monitoramento
da 2D Consultores". O menu lateral continua com a logo da 2D. Só o container web do Zabbix é recriado (segundos fora
do ar, sem perder dado: o servidor e o banco não param).

```sh
# Pasta do docker-compose do Zabbix (hoje dentro do repositório do Lens, em monitoramento/)
DIR=$(docker inspect zabbix-2d-zabbix-web-1 --format '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}')
echo "$DIR"
cp "$DIR/docker-compose.yml" "$DIR/docker-compose.yml.antes-hubble"
# As três montagens da marca passam a apontar para o 2d-hubble (caminho absoluto)
sed -i 's#- \./marca/brand.conf.php:#- /PRODUCAO/2d-hubble/marca/brand.conf.php:#; s#- \./marca:/usr/share/zabbix/rebranding#- /PRODUCAO/2d-hubble/marca:/usr/share/zabbix/rebranding#; s#- \./marca/tema-2d.css:#- /PRODUCAO/2d-hubble/marca/tema-2d.css:#' "$DIR/docker-compose.yml"
grep -n '2d-hubble/marca' "$DIR/docker-compose.yml"     # precisa listar as 3 linhas
cd "$DIR" && docker compose up -d --no-deps zabbix-web
```

Se o `grep` não listar as 3 linhas, volte o arquivo (`cp docker-compose.yml.antes-hubble docker-compose.yml`), não
recrie o container e anote no relatório. Conferir: abrir `http://187.77.56.125:6710` numa janela anônima; a tela de
login mostra a logo do HUBBLE e, depois de entrar, o tema escuro da 2D continua igual.

Observação: o `docker-compose.yml` fica alterado dentro do repositório do Lens na VPS. Não dar `git checkout` nesse
arquivo. Ele sai do repositório do Lens na limpeza já prevista (`docs/PENDENCIAS.md`, ponto 12).

## 10. Conferir depois de 30 minutos

```sh
tail -3 /PRODUCAO/2d-lens-monitor/coletor-*.log           # sem erro repetido
crontab -l | grep coletor.py                              # as 8 linhas do passo 2
```

No Zabbix:

- **Monitoramento → Problemas**: nenhum "Coletor de logs parado", nenhum "Banco DW (77) fora do alcance", nenhum de
  "texto obrigatório". "Muitos erros nos logs" pode aparecer (é o objetivo); anote quais.
- **Dados recentes → vps-187**: `dw.conexao` = 1; itens do Linux chegando (CPU utilization, Memory utilization,
  `/hostfs`: Space utilization, Number of processes na casa das centenas).
- **Dados recentes → pg-2d-hub e pg-zabbix**: Ping = 1, conexões e tamanho do banco com valor.
- **Coleta de dados → Hosts → vps-187 → Itens**, filtro "Não suportado": sobrar poucos itens (nenhum `docker.image`).
  Anote quantos e as chaves.
- **Painel 2D Lens**: o APDEX continua chegando.

---

## Relatório

Mandar ao Erick, em poucas linhas, **só o que não deu certo e por quê**: passo, mensagem de erro e o que ficou de fora
(produto com `código 1`, host inexistente, item não suportado, banco sem Ping, sonda que falhou no texto). Não mandar
token nem senha.
