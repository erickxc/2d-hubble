# VPS 187: coletores, métricas da máquina, bancos, Docker, sondas e marca

Passo a passo para o admin da VPS 187 executar (de preferência no Claude Code dele, dentro da própria VPS). Versão de
02/12/2026, revisada. Substitui o [INSTALAR-COLETORES-VPS187.md](INSTALAR-COLETORES-VPS187.md).

As decisões já estão tomadas: execute os passos **em ordem, sem pedir confirmação**. Um passo que falhar não impede os
outros (salvo onde está escrito "pare"): anote e siga. No fim, mande ao Erick, em poucas linhas, **só o que não deu
certo e por quê** (modelo no fim do documento).

Depois deste documento, o admin da VPS 77 executa o [ADMIN-VPS77.md](ADMIN-VPS77.md). Os dois são independentes:
nenhum passo da 77 depende de mudança na 187.

Tempo estimado: 45 a 60 minutos, a maior parte esperando o Zabbix receber os dados.

---

## Contexto: como o monitoramento funciona

Ler antes de começar. Cada item explica uma peça que os passos abaixo mexem.

- **Zabbix.** Roda nesta VPS em containers do projeto Docker Compose `zabbix-2d`. São quatro containers:
  - `zabbix-2d-zabbix-server-1`: o servidor;
  - `zabbix-2d-zabbix-web-1`: o site, em `http://187.77.56.125:6710` e, dentro da VPS, `http://127.0.0.1:8080`;
  - `zabbix-2d-postgres-1`: o banco do Zabbix;
  - `zabbix-2d-zabbix-agent-1`: o agente desta máquina.

  O arquivo `docker-compose.yml` desse projeto fica hoje **dentro do repositório do Lens** (`/PRODUCAO/2d-lens/...`). Por
  isso os comandos de compose deste documento sempre informam o projeto e o arquivo de forma explícita (passo 5).
- **Agente.** É o `zabbix-agent2` 7.0, em container. A raiz da máquina está montada nele em `/hostfs`. O servidor
  pergunta e o agente responde (modo passivo), pelo nome `zabbix-agent`, porta 10050. Dois hosts do Zabbix usam
  **o mesmo agente**:
  - **`Zabbix server`**: template oficial **Linux by Zabbix agent**. Já mede a máquina inteira (CPU, memória, swap,
    uptime, disco em `/hostfs`), porque CPU e memória são lidas do kernel, que é o mesmo dentro e fora do container.
  - **`vps-187`**: template **2D · VPS**, que é o Docker (containers) mais CPU, carga, memória e disco próprios. É
    deste host que os painéis da 2D leem.
- **Coletores.** Ficam no repositório `github.com/erickxc/2d-hubble`, nesta VPS em `/PRODUCAO/2d-hubble`. Há um
  coletor por produto: `python3 coletor.py <produto>`, chamado pelo cron. Cada rodada:
  - lê o `docker logs` dos containers do produto desde a rodada anterior;
  - envia ao Zabbix pela API (`http://127.0.0.1:8080/api_jsonrpc.php`), com o token de
    `/PRODUCAO/2d-lens-monitor/zabbix-token.txt`;
  - grava o ponto onde parou em `/PRODUCAO/2d-lens-monitor/estado-<produto>.json`. Por isso nada se perde nem se repete
    entre rodadas, mesmo trocando a pasta do repositório.
- **O que cada rodada grava.**
  - No host do produto (`2d-apura`, `2d-pregao`…):
    - `app.log.erros`: quantas linhas de erro houve na rodada;
    - `app.log.erro`: as próprias linhas;
    - `produto.cpu` e `produto.memoria`: a soma dos containers, calculada pelo Zabbix.
  - No `vps-187`:
    - `app.log.rodada["<produto>"]`: o sinal de vida do coletor;
    - `dw.conexao`: se a 187 alcança o banco DW da 77; só na rodada do Lens.
  - O painel **2D HUBBLE** mostra esses itens. Os alertas usam esses itens.

### O que mudou desde a instalação de 30/11

- O repositório mudou de nome: `observabilidade-2d` virou **`2d-hubble`**.
- **Baixar XML e Virada saem do monitoramento.** Ficam sem coletor, sem alerta, sem sonda e sem itens de container.
  Os produtos em si continuam rodando normalmente.
- **Evolution** entra só com logs, a cada 30 min. O banco do Evolution não é monitorado (decisão do Erick).
- **Harmonização** passa a rodar a cada 5 min, porque agora mede uso, como o Pregão.
- Dois bancos PostgreSQL desta VPS passam a ser monitorados por dentro: conexões, tamanho, bloqueios, consultas
  lentas. São o do **2D Hub** e o **do próprio Zabbix**.
- A tela de login do Zabbix passa a mostrar a logo do **2D HUBBLE**. A marca sai do repositório do Lens e vai para o
  `2d-hubble`.

### Já feito pelo Erick, pela API do Zabbix (02/12/2026). Não refazer

- Itens `app.log.erros` nos 16 hosts de produto e `dw.conexao` no `vps-187`.
- Alerta **"Banco DW (77) fora do alcance da VPS 187"** (Alta).
- Alertas **"Muitos erros nos logs: <produto>"** (Média) nos 16 produtos.
- Itens `produto.cpu` e `produto.memoria` nos 8 produtos desta VPS. Já estão calculando.
- Gatilho "Coletor de logs parado: baixar-xml": apagado.
- Hosts `vps-77` e `pg-dw` criados **desativados**. O admin da 77 ativa os dois.
- Os alertas de **coletor parado** que faltam (Evolution; Harmonização com prazo de 15 min; os 8 da 77): o Erick cria
  com o script `zabbix-alertas-e-hosts.ps1`, **depois** do seu relatório. Eles dependem do cron novo; criados antes,
  abririam alerta à toa.

## Não tocar

- **Containers de produto**: não parar, não reiniciar, não recriar.
- **Containers do Zabbix**: só o **agente** e o **web** são recriados, uma vez, no passo 5. O servidor e o banco do
  Zabbix não param em nenhum momento.
- **Repositório do Lens** (`/PRODUCAO/2d-lens`): a única mudança permitida é no `docker-compose.yml` do Zabbix (passo 5),
  com cópia antes. Não dar `git pull`, `git checkout`, `git stash` nem `git reset` nele por causa disso.
- **`/PRODUCAO/2d-lens-monitor`**: não apagar nem editar `zabbix-token.txt`, `ultimo.txt`, `estado-*.json` e
  `pendentes-*.json`. Eles guardam onde cada coletor parou.
- **Banco do Evolution** (`evolution-2d-postgres-1`): não criar usuário nem ligar ao agente.
- **Template "2D · VPS"**: não apagar itens nem gatilhos dele. Uma versão anterior deste documento mandava apagar, e
  isso não é mais necessário (ver passo 6.1).
- **Senhas**: são geradas na hora (passo 4) e coladas só na macro secreta do Zabbix. Não gravar em arquivo, não mandar no
  relatório. O token do Zabbix também nunca vai para o relatório.

---

## 1. Atualizar o repositório e testar o coletor

Na primeira vez depois da troca de nome, mova a pasta e troque o endereço do GitHub. Nada se perde: o estado dos
coletores fica em `/PRODUCAO/2d-lens-monitor`, que não muda.

```sh
if [ -d /PRODUCAO/observabilidade-2d ] && [ ! -e /PRODUCAO/2d-hubble ]; then mv /PRODUCAO/observabilidade-2d /PRODUCAO/2d-hubble; fi
ls -d /PRODUCAO/observabilidade-2d /PRODUCAO/2d-hubble 2>&1    # só a 2d-hubble pode existir
cd /PRODUCAO/2d-hubble && git remote set-url origin https://github.com/erickxc/2d-hubble.git && git pull --ff-only
git log -1 --format='%h %s'
python3 coletor.py --teste        # precisa imprimir, na última linha: ok
```

O que cada linha faz e o que fazer se der errado:

- **Pastas.** Se as duas pastas existirem (alguém já clonou a nova), **pare** e reporte. Não apague nenhuma das duas.
- **`git pull --ff-only`.** Recusa atualizar se houver mudança local na pasta. Se recusar, rode `git status` e reporte
  a lista de arquivos. Não descarte nada.
- **`--teste`.** Testa a lógica do coletor com um Zabbix simulado: não envia nada ao Zabbix de verdade. Se não imprimir
  `ok`, **pare** e reporte a saída: os passos 2 e 3 dependem do coletor novo.

Faça o passo 2 logo em seguida. Até lá, as linhas antigas do cron apontam para a pasta antiga, que não existe mais. Uma
rodada perdida não faz falta: a próxima recupera o que ficou para trás.

## 2. Cron: um bloco novo com os 8 coletores

O bloco inteiro dos coletores é trocado pelo bloco final. Assim não sobra linha velha: nem Baixar XML, nem caminho
antigo.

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
crontab -l | grep -c 'observabilidade-2d'      # precisa dar 0
crontab -l | grep -c -e baixar -e virada       # precisa dar 0
crontab -l | grep -c 'coletor-logs-docker.py'  # precisa dar 0 (o coletor antigo do Lens não pode voltar)
```

- **`grep -v 'coletor.py'`** tira só as linhas dos coletores. O resto do cron fica igual. Para ver a diferença, use
  `diff` entre a cópia e `crontab -l`.
- **Contagens.** Se alguma contagem não bater, reporte a saída de `crontab -l | grep -n -e coletor -e observabilidade`.
  Não volte a cópia: o bloco novo é o certo.
- **Outra linha de cron.** Se Baixar XML ou Virada tiverem outra linha de cron que só sirva ao monitoramento (outro
  script, outro usuário, `/etc/cron.d`), tire também, com cópia antes. Linha que roda o **produto** em si não é
  monitoramento: não mexa.

## 3. Rodar cada coletor na mão, duas vezes

```sh
cd /PRODUCAO/2d-hubble
for p in lens apura pregao harmonizacao hub alcance opti-web evolution; do python3 coletor.py $p; echo "$p: código $?"; done
sleep 60
for p in lens apura pregao harmonizacao hub alcance opti-web evolution; do python3 coletor.py $p; echo "$p: código $?"; done
```

Por que duas vezes: o coletor cria os itens que faltam, e o Zabbix leva alguns segundos para aceitar valor num item
novo.

- **Primeira volta.** É normal aparecer "valor(es) para reenviar: Item is not in configuration cache". Esses valores
  ficam numa fila e vão na rodada seguinte.
- **Segunda volta.** Todos devem dar `código 0`.
- **`código 2`.** O Zabbix está indisponível ou recusou o token. **Pare** este passo e reporte a mensagem.
- **`código 1` num produto.** Um container tem outro nome ou um item foi recusado. Siga e anote a linha de erro.
- **"host 2d-… não existe no Zabbix".** Anote. Os logs do produto continuam chegando; só erros, CPU e memória dele
  ficam de fora.

Itens que devem aparecer em **Monitoramento → Dados recentes** depois da segunda volta:

| Host | Itens |
|---|---|
| `2d-lens`, `2d-apura`, `2d-pregao`, `2d-harmonizacao`, `2d-2d-hub`, `2d-alcance`, `2d-opti-web-187`, `2d-evolution-2d` | `app.log.erros` (número, inclusive 0), `app.log.erro` (texto; só tem valor se houve erro), `produto.cpu` e `produto.memoria` |
| `vps-187` | `dw.conexao` (1 = a 187 alcança o banco DW da 77), `app.log.rodada["evolution"]`, `app.log["evolution-2d-evolution-1"]`, `app.log["evolution-2d-redis-1"]` |
| `2d-pregao` e `2d-harmonizacao` | itens `uso.*` (visitas, requisições, erros 5xx, telas) |

## 4. Usuário de monitoramento nos bancos `2d-hub-postgres-1` e `zabbix-2d-postgres-1`

O template **PostgreSQL by Zabbix agent 2** lê o banco a partir do agente. Ele mede conexões, tamanho, cache,
bloqueios, replicação e consultas lentas. Para isso precisa de um usuário de leitura de estatísticas em cada banco.
**O banco do Evolution fica de fora.**

O agente precisa do plugin de PostgreSQL. Confira:

```sh
docker exec zabbix-2d-zabbix-agent-1 ls /usr/sbin/zabbix-agent2-plugin/ 2>/dev/null    # precisa listar ...postgresql
```

Se o plugin não aparecer: pule os passos 4, 5.2 e 6.2 e reporte. Para ter o plugin, a imagem do agente teria de ser
trocada, e isso fica para depois.

Crie o usuário. A senha é gerada na hora e aparece **uma vez** na tela. Ela vai direto para a macro secreta do passo
6.2. O comando pode ser repetido: se o usuário já existir, só troca a senha.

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

- **`pg_monitor`.** É o papel do próprio PostgreSQL feito para monitoramento. Lê estatísticas (`pg_stat_*`), não lê
  as tabelas de dados e não altera nada.
- **As senhas.** Guarde as duas só até colá-las no 6.2. Depois limpe a tela (`clear`). Não grave em arquivo.
- **"database postgres does not exist".** Troque `-d postgres` por um banco que exista
  (`docker exec <C> sh -c 'psql -U "$POSTGRES_USER" -l'`). Anote esse nome: ele vai na macro `{$PG.DATABASE}` do 6.2.

## 5. Compose do Zabbix: três ajustes, uma recriação

Três mudanças no mesmo arquivo. Depois, **só o agente e o web** são recriados, uma vez.

| Ajuste | Serviço | Para quê |
|---|---|---|
| `pid: "host"` | agente | O template Linux passa a contar os processos da máquina. Hoje vê só o próprio processo: `proc.num` = 1. |
| Rede do 2D Hub | agente | O agente alcança o `2d-hub-postgres-1`. O banco do Zabbix já está na rede do próprio compose. |
| Pasta da marca | web | A tela de login mostra a logo do 2D HUBBLE. Logos, rodapé e tema passam a vir de `/PRODUCAO/2d-hubble/marca`. |

### 5.1 Achar o projeto, o arquivo e os serviços

**Importante:** o `docker compose` tem de receber o nome do projeto (`-p`) e o arquivo (`-f`) exatos.

Rodado sem eles dentro da pasta do Lens, o compose usaria outro nome de projeto. Aí criaria um **segundo Zabbix,
vazio**, em vez de atualizar o atual. Os comandos abaixo leem esses valores do próprio container.

```sh
A=zabbix-2d-zabbix-agent-1; W=zabbix-2d-zabbix-web-1
PROJ=$(docker inspect $A --format '{{ index .Config.Labels "com.docker.compose.project" }}')
DIR=$(docker inspect $A --format '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}')
ARQ=$(docker inspect $A --format '{{ index .Config.Labels "com.docker.compose.project.config_files" }}')
SVC_AGENTE=$(docker inspect $A --format '{{ index .Config.Labels "com.docker.compose.service" }}')
SVC_WEB=$(docker inspect $W --format '{{ index .Config.Labels "com.docker.compose.service" }}')
DC="docker compose -p $PROJ $(echo "$ARQ" | tr ',' '\n' | sed 's/^/-f /' | tr '\n' ' ')"
echo "projeto=$PROJ | pasta=$DIR | arquivo(s)=$ARQ | agente=$SVC_AGENTE | web=$SVC_WEB"
cd "$DIR" && $DC config -q && echo "compose lido sem erro"
$DC ps --format '{{.Name}}'      # precisa listar os 4 containers zabbix-2d-* e nenhum outro
```

**Pare o passo 5** e reporte as duas saídas se acontecer qualquer um destes:

- o `projeto` não for `zabbix-2d`;
- o `config -q` der erro;
- o `ps` não listar exatamente os 4 containers do Zabbix.

Os passos seguintes usam `$DC`, `$SVC_AGENTE` e `$SVC_WEB`. Se abrir outro terminal, rode o bloco de novo.

Cópia do arquivo antes de mexer. Se forem vários arquivos, copie o que tiver os serviços do agente e do web:

```sh
F=$(echo "$ARQ" | cut -d, -f1); cp "$F" "$F.antes-hubble-$(date +%F-%H%M)"; echo "editando: $F"
```

### 5.2 Rede do banco do 2D Hub

```sh
docker inspect 2d-hub-postgres-1 --format 'rede do banco do 2D Hub: {{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}'
docker inspect $A --format 'redes do agente: {{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}'
grep -n -A3 "^ *$SVC_AGENTE:" "$F"; grep -n '^networks:' "$F"     # como o serviço e as redes estão escritos hoje
```

Se o agente ainda não está na rede do banco, faça três coisas no arquivo:

1. **Acrescente** `pid: "host"` ao serviço do agente.
2. **Acrescente** a rede ao serviço. A lista precisa repetir as redes que ele já usa: se o serviço não tem
   `networks:`, ele está só na `default`, que tem de continuar na lista.
3. **Declare** a rede como externa no bloco `networks:` do fim do arquivo. Se esse bloco não existe, crie; se existe,
   acrescente.

O resultado fica assim (indentação de 2 espaços, igual ao resto do arquivo):

```yaml
services:
  zabbix-agent:                 # o nome que apareceu em $SVC_AGENTE
    # ...o que já existe fica igual...
    pid: "host"
    networks:
      - default                 # se o serviço já tinha uma lista networks:, mantenha os itens dela em vez deste
      - rede-2d-hub
networks:
  rede-2d-hub:
    external: true
    name: <nome real da rede do banco, mostrado na primeira linha acima, ex.: 2d-hub_default>
```

O que cada parte faz:

- **`rede-2d-hub`.** É só um apelido dentro deste arquivo. O nome real fica em `name:`.
- **`default`.** É a rede do próprio compose do Zabbix. É por ela que o servidor acha o agente pelo nome
  `zabbix-agent`, e por ela o agente alcança o banco do Zabbix.
- **Rede que o agente já tem.** Se a rede do banco já aparece entre as redes do agente, não acrescente rede. Faça só o
  `pid: "host"`.
- **`network_mode: host`.** Não use no agente. O servidor deixaria de achá-lo pelo nome.

### 5.3 Pasta da marca no serviço web

As três montagens da marca passam a apontar para `/PRODUCAO/2d-hubble/marca`:

```sh
sed -i 's#- \./marca/brand.conf.php:#- /PRODUCAO/2d-hubble/marca/brand.conf.php:#; s#- \./marca:/usr/share/zabbix/rebranding#- /PRODUCAO/2d-hubble/marca:/usr/share/zabbix/rebranding#; s#- \./marca/tema-2d.css:#- /PRODUCAO/2d-hubble/marca/tema-2d.css:#' "$F"
grep -n 'marca' "$F"      # as 3 linhas de marca precisam começar com /PRODUCAO/2d-hubble/marca
ls /PRODUCAO/2d-hubble/marca   # brand.conf.php, logo-login.png, logo-sidebar.png, logo-compacto.png, tema-2d.css
```

Se as 3 linhas não mudaram: edite à mão. Em cada uma, troque só a parte antes de `:/usr/share/zabbix/...` por
`/PRODUCAO/2d-hubble/marca/...`. Isso acontece se no arquivo da VPS as linhas estiverem escritas de outro jeito, por
exemplo com caminho absoluto.

### 5.4 Conferir e recriar só o agente e o web

```sh
cd "$DIR" && $DC config -q && echo "compose ok"
$DC config | grep -n -e 'pid: host' -e '2d-hubble/marca'          # 1 linha de pid e 3 de marca
$DC up -d --no-deps "$SVC_AGENTE" "$SVC_WEB"
docker ps --format '{{.Names}} {{.Status}}' | grep zabbix-2d       # os 4 "Up"; server e postgres com o tempo de antes
docker inspect $A --format 'pid={{.HostConfig.PidMode}} | redes: {{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}'
docker exec $A sh -c 'ls /proc | grep -c "^[0-9]"'                 # centenas = vê os processos da máquina
```

O que observar:

- **`config -q` com erro.** Não suba. Volte a cópia (`cp "$F.antes-hubble-..." "$F"`) e reporte a mensagem.
- **Servidor e banco.** `zabbix-2d-zabbix-server-1` e `zabbix-2d-postgres-1` precisam continuar com o mesmo tempo de
  "Up". O `--no-deps` impede que eles sejam recriados.
- **"System name has changed" no host `Zabbix server`.** O agente recriado ganha outro nome interno, então esse aviso
  pode aparecer. É esperado: feche o problema.
- **Login.** Abra `http://187.77.56.125:6710` numa janela anônima. A tela de login mostra a logo do **2D HUBBLE** e o
  rodapé "2D HUBBLE · Monitoramento da 2D Consultores". Depois de entrar, o tema escuro da 2D continua igual.

Daqui em diante:

- **Logos.** Um `git pull` no `2d-hubble` troca as logos na hora, porque a pasta é montada inteira.
- **Rodapé ou tema.** Uma troca no `brand.conf.php` ou no `tema-2d.css` exige recriar o web: `$DC up -d --no-deps
  "$SVC_WEB"`. Esses dois são montados como arquivo avulso.
- **Repositório do Lens.** O `docker-compose.yml` fica alterado dentro dele. Não dar `git checkout` nesse arquivo. Ele
  sai do repositório do Lens na limpeza já prevista (`docs/PENDENCIAS.md`, ponto 12).

## 6. No Zabbix (web)

Menus do Zabbix 7.0 em português.

### 6.1 Host `Zabbix server`: só os discos e a rede certos

O host `Zabbix server` já tem o template **Linux by Zabbix agent** e já mede a máquina inteira. Dois ajustes evitam
números falsos:

- **Discos.** Hoje a descoberta acha `/hostfs` (a máquina, certo) e também `/etc/hosts`, `/etc/hostname` e
  `/etc/resolv.conf`. São arquivos que o Docker monta no container e repetem o mesmo disco 3 vezes.
- **Rede.** A descoberta de rede mede a placa virtual do container do agente, não a da máquina.

O que fazer:

1. **Coleta de dados → Hosts → Zabbix server → Macros (do host) → Adicionar**: `{$VFS.FS.FSNAME.MATCHES}` = `^/hostfs$`.
   Atualizar.
2. **Coleta de dados → Hosts → Zabbix server → Descoberta**: marcar **Network interface discovery** → **Desativar**.

Os itens de `/etc/...` somem sozinhos em até 7 dias, porque a descoberta os marca como perdidos. Não precisa apagar à
mão.

Não vincule o template Linux ao `vps-187`. A versão anterior deste documento mandava fazer isso apagando três itens do
template 2D · VPS. Teria três efeitos ruins:

- apagaria o histórico de CPU e memória da 187;
- quebraria os cartões dos painéis;
- mediria duas vezes o que o `Zabbix server` já mede.

### 6.2 Hosts dos bancos (`pg-2d-hub` e `pg-zabbix`)

Pule se o passo 4 foi pulado. Cada banco vira um host próprio, para os itens `pgsql.*` dos dois não colidirem.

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
| Macro `{$PG.PASSWORD}` | a senha do passo 4, tipo **Texto secreto** | idem (a outra senha) |
| Macro `{$PG.DATABASE}` | só se no passo 4 o banco `postgres` não existia: o nome usado lá | idem |

Por que esses valores:

- **Interface.** A interface é a mesma do `vps-187`: o mesmo agente atende os dois hosts.
- **Endereço do banco.** O agente chega ao banco pelo nome do container, por isso a rede do passo 5.2.

Depois de 2 minutos, em **Monitoramento → Dados recentes**, filtre pelo host `pg-2d-hub` e depois `pg-zabbix`. O item
**Ping** (`pgsql.ping`) tem de dar `1`. Se der `0` ou "não suportado", a mensagem do item diz o motivo:

- **"connection refused" ou "no such host".** O agente não está na rede do banco: confira o 5.2.
- **"password authentication failed".** A macro `{$PG.PASSWORD}` não bate. Repita o passo 4 só para aquele banco e cole
  a senha nova.
- **"no pg_hba.conf entry".** O banco recusa conexão pela rede. Reporte e não altere o `pg_hba.conf`.
- **"unknown metrics" ou "plugin".** O plugin de PostgreSQL não carregou no agente. Reporte.

## 7. Docker: imagens e containers fora do monitoramento

### 7.1 Imagens (~140 itens "não suportado")

A descoberta de imagens do Docker cria um item por imagem. Ninguém usa esses itens e quase todos ficam "não
suportado", o que polui a lista de problemas do Zabbix.

Item descoberto só some pela própria descoberta. Por isso a ordem é:

1. a descoberta passa a não achar nenhuma imagem;
2. ela apaga os itens na hora;
3. ela é desligada.

Os ajustes são feitos no template **Docker by Zabbix agent 2**. É ele que tem a regra, e assim vale também para o
`vps-77`, que usa o Docker direto.

1. **Coleta de dados → Templates → Docker by Zabbix agent 2 → Macros**: trocar o valor de
   `{$DOCKER.LLD.FILTER.IMAGE.MATCHES}` (hoje `.*`) por:

   ```
   ^NENHUMA$
   ```

   Nenhuma imagem tem esse nome, então a descoberta não acha nenhuma.
2. **Mesmo template → Descoberta → Images discovery**: "Excluir recursos perdidos" = **Imediatamente**. Atualizar.
3. **Coleta de dados → Hosts → vps-187 → Descoberta → Images discovery → Executar agora**.
4. Em 2 minutos, **Coleta de dados → Hosts → vps-187 → Itens**, busca por chave `docker.image`: precisa dar **0**.
5. **Coleta de dados → Templates → Docker by Zabbix agent 2 → Descoberta → Images discovery**: **Desativar**.

Se o passo 4 ainda mostrar itens, rode o 3 de novo e espere mais 2 minutos antes do 5. Com a regra desligada, os itens
ficam para sempre.

Observação: se um dia o template oficial do Docker for reimportado (atualização do Zabbix), estes ajustes voltam ao
padrão e precisam ser refeitos.

### 7.2 Containers do Baixar XML e da Virada

Confira os nomes reais:

```sh
docker ps -a --format '{{.Names}}' | grep -i -e baixar -e virada
```

Em 02/12/2026 eram: `baixar-xml`, `baixar-xml-automacao-pendentes`, `baixar-xml-automacao-solicitados`,
`virada-backend-1` e `virada-frontend-1`.

**Coleta de dados → Hosts → vps-187 → Macros (do host) → Adicionar**: `{$DOCKER.LLD.FILTER.CONTAINER.NOT_MATCHES}`
com o valor abaixo, copiado exatamente, com uma barra vertical simples:

```
^/?(baixar-xml|virada)
```

Se algum nome não começa com `baixar-xml` nem com `virada`, inclua o começo dele dentro dos parênteses, separado por
`|`.

Na próxima descoberta, em até 15 minutos, os itens desses containers saem do monitoramento: são desativados na hora e
apagados em 7 dias. Os containers continuam rodando; o Zabbix só para de olhar para eles.

## 8. Alertas do Baixar XML e da Virada

Baixar XML e Virada saem do monitoramento. No `vps-187` (**Coleta de dados → Hosts → vps-187 → Gatilhos**), apagar:

- os três "Container parado" do `baixar-xml`, `baixar-xml-automacao-pendentes` e `baixar-xml-automacao-solicitados`;
- os gatilhos da Virada (busque por "virada" no nome).

Ainda no `vps-187`, em **Itens**, apagar os itens do coletor do Baixar XML:

- `app.log["baixar-xml"]`
- `app.log["baixar-xml-automacao-pendentes"]`
- `app.log["baixar-xml-automacao-solicitados"]`
- `app.log.rodada["baixar-xml"]`

**Coleta de dados → Hosts → 2d-baixar-xml**: **Desativar** o host. A sonda do site para junto. Não existe host da
Virada no Zabbix; se aparecer um, desative também.

Os outros alertas não são com você:

- **Já existem:** os de erros nos logs e do banco DW.
- **O Erick cria depois do seu relatório:** os de coletor parado que faltam (ver "Já feito pelo Erick").

## 9. Sondas: texto obrigatório na página

Hoje a sonda de cada site só confere o código HTTP. Um site que devolve 200 com uma página de erro passa como ok, por
exemplo: uma página do proxy, um "502" dentro do HTML ou uma página em branco. A partir daqui, a sonda passa a exigir
um texto que só existe na página certa.

### 9.1 No template

**Coleta de dados → Templates → 2D · Site**:

1. **Macros**: criar `{$TEXTO}` com valor **vazio**.
2. **Cenários web → Site → Passos → Página**: "Texto obrigatório" = `{$TEXTO}`. Atualizar.

Com `{$TEXTO}` vazio nada muda: texto vazio casa com qualquer página. Só os hosts que ganharem a macro com valor passam
a conferir o texto.

### 9.2 Por host

**Coleta de dados → Hosts → (host) → Macros (do host) → Adicionar** `{$TEXTO}` com o valor da tabela. O texto foi
conferido na página real em 02/12/2026.

O campo é uma expressão regular. Por isso nenhum valor usa `|`, `.`, `(`, `)`, `[`, `]` nem acento.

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

Ficam **sem** `{$TEXTO}`:

- **Respostas sem corpo**, em que o código é a prova: `2d-apura-api` (401), `2d-578-api` (404),
  `2d-file-server-raptor` (401), `2d-minio` (200) e `2d-2d-acessos-api` (404).
- **`2d-lens`**: já confere texto nos cenários próprios. Não mexer.
- **`2d-metabase`**: não respondeu em 02/12/2026. Fica sem texto até voltar; o Erick escolhe o texto depois.

Depois de 5 minutos, em **Monitoramento → Web**, nenhum host da tabela pode estar com "texto obrigatório não
encontrado". Se algum estiver:

1. abra a URL no navegador;
2. se o site está certo e só o texto mudou, apague a macro `{$TEXTO}` desse host;
3. anote o host no relatório.

## 10. Conferir depois de 30 minutos

```sh
tail -3 /PRODUCAO/2d-lens-monitor/coletor-*.log           # sem erro repetido
crontab -l | grep coletor.py                              # as 8 linhas do passo 2
```

No Zabbix:

- **Monitoramento → Problemas**: não pode haver nenhum destes:
  - "Coletor de logs parado";
  - "Banco DW (77) fora do alcance";
  - "texto obrigatório";
  - problema de agente indisponível.

  "Muitos erros nos logs" pode aparecer: é para isso que ele existe. Anote quais.
- **Dados recentes → vps-187**: `dw.conexao` = 1; `app.log.rodada[...]` dos 8 produtos com horário recente.
- **Dados recentes → Zabbix server**: "Number of processes" na casa das centenas (efeito do `pid: host`).
- **Dados recentes → pg-2d-hub e pg-zabbix**: Ping = 1, conexões e tamanho do banco com valor.
- **Coleta de dados → Hosts → vps-187 → Itens**, filtro "Não suportado": sobram poucos e nenhum `docker.image`. Anote
  quantos e as chaves.
- **Painel 2D HUBBLE** (Painéis → 2D HUBBLE): na aba Produtos, clicar em Apura mostra a logo do Apura, os cartões e os
  gráficos de CPU e memória com dados. "Erros nos logs" pode estar em 0.

---

## Relatório para o Erick

Mandar, em poucas linhas, **só o que não deu certo e por quê**:

- o passo e a mensagem de erro;
- o que ficou de fora: produto com `código 1`, host inexistente, item não suportado, banco sem Ping, sonda que falhou
  no texto, contagem do cron que não bateu.

Se tudo deu certo, uma linha basta: "187 ok". Não mandar token nem senha.
