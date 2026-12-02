# VPS 77: agente do Zabbix, banco DW e coletores de log

Passo a passo para o admin da VPS 77 executar (de preferência no Claude Code dele, dentro da própria VPS). Versão de
02/12/2026, revisada.

As decisões já estão tomadas: execute os passos **em ordem, sem pedir confirmação**. Um passo que falhar não impede os
outros (salvo onde está escrito "pare"): anote e siga. No fim, mande ao Erick, em poucas linhas, **só o que não deu
certo e por quê** (modelo no fim do documento).

Tudo aqui roda **na VPS 77**. Nenhum passo mexe na VPS 187: a versão anterior pedia para abrir a porta 10051 lá, e isso
não é mais necessário (ver "Contexto").

Tempo estimado: 40 a 60 minutos.

---

## Contexto: o que a 77 ganha e como funciona

- **Onde o Zabbix roda.** O Zabbix da 2D roda na VPS 187 (`187.77.56.125`, site em `http://187.77.56.125:6710`). Hoje
  a VPS 77 (`77.37.126.180`) só é vista de fora, pelas sondas dos sites. Não há nenhuma métrica da máquina, dos
  containers nem do banco DW.
- **O que a 77 terá depois deste documento:**
  - **Agente** `zabbix-agent2` 7.0, instalado no sistema (não em container), com dois templates:
    - **Linux by Zabbix agent**: CPU, memória, swap, discos, rede, processos;
    - **Docker by Zabbix agent 2**: cada container, com CPU, memória e situação.
  - **Banco DW** (PostgreSQL na porta 54320) medido por dentro, com o template **PostgreSQL by Zabbix agent 2**:
    conexões, tamanho dos bancos, bloqueios, consultas lentas.
  - **Coletores de log** (`coletor.py`) dos 8 produtos da 77: Price, Metabase, MinIO, Raptor, 578, Controle DARJ, Book
    Tevah e 2D Acessos.
- **Comunicação.** O agente é **passivo**: só a 187 abre conexão, na porta **10050** da 77, para perguntar os valores.
  A 77 não precisa falar com a porta 10051 da 187. Os coletores falam com o site do Zabbix (porta 6710 da 187), que já
  é aberta.
- **Já cadastrado pelo Erick (02/12/2026), desativado.** Ativos e sem o agente, os hosts abririam alerta de "agente
  indisponível". Por isso estão desativados até o passo 4:
  - **`vps-77`** (nome visível "VPS 77"), com os templates Linux e Docker e a interface `77.37.126.180:10050`;
  - **`pg-dw`** (nome visível "Banco DW (77)"), com o template do PostgreSQL e as macros de conexão e usuário. Falta
    só a senha.
- **Já criado pelo Erick:** os alertas "Muitos erros nos logs" dos 8 produtos. Os alertas "Coletor de logs parado" o
  Erick cria **depois do seu relatório**: eles só podem ser criados depois que os coletores rodarem pela primeira vez.

## Não tocar

- **Containers de produto e o banco DW**: não parar, não reiniciar, não recriar.
- **Banco DW**: a **única** mudança é criar o usuário de monitoramento do passo 3. Esse usuário só lê estatísticas.
  Não rodar nenhuma outra consulta no DW: nem `SELECT` em tabela, nem `VACUUM`, nada.
- **Configuração do PostgreSQL** (`postgresql.conf`, `pg_hba.conf`): não alterar.
- **Firewall**: só acrescentar a regra do passo 2.3. Não apagar regra existente nem desligar o firewall. **Não instalar
  o pacote `iptables-persistent`**: no Ubuntu ele desinstala o `ufw`.
- **Senhas e token**:
  - a senha do banco é gerada na hora (passo 3) e colada só na macro secreta do Zabbix;
  - o token da API fica só no arquivo do passo 1.2;
  - nenhum dos dois vai para outro arquivo nem para o relatório.

---

## 1. Repositório e token dos coletores

### 1.1 Repositório

```sh
mkdir -p /PRODUCAO
[ -d /PRODUCAO/2d-hubble/.git ] && (cd /PRODUCAO/2d-hubble && git pull --ff-only) || git clone https://github.com/erickxc/2d-hubble.git /PRODUCAO/2d-hubble
cd /PRODUCAO/2d-hubble && git log -1 --format='%h %s'
python3 --version                    # 3.8 ou maior
python3 coletor.py --teste           # precisa imprimir, na última linha: ok
```

- **Repositório privado.** Se o clone pedir login, use a sua conta do GitHub, que precisa ter acesso ao repositório
  `erickxc/2d-hubble`, ou um token pessoal com leitura. Sem acesso: **pare os passos 1 e 5** e reporte. O Erick libera
  o acesso.
- **`--teste`.** Testa a lógica do coletor com um Zabbix simulado: não envia nada. Sem `ok`: pare os passos 1 e 5 e
  reporte a saída.

### 1.2 Token da API

O coletor da 77 usa o mesmo usuário de API do coletor da 187. Copie o token de lá sem exibir na tela:

```sh
mkdir -p /PRODUCAO/2d-lens-monitor
scp root@187.77.56.125:/PRODUCAO/2d-lens-monitor/zabbix-token.txt /PRODUCAO/2d-lens-monitor/zabbix-token.txt
chmod 600 /PRODUCAO/2d-lens-monitor/zabbix-token.txt
wc -c /PRODUCAO/2d-lens-monitor/zabbix-token.txt     # 64 ou 65 caracteres
```

Sem acesso SSH da 77 para a 187: peça o arquivo ao admin da 187 por um canal privado. Grave no mesmo caminho e rode o
`chmod 600`. O token nunca vai para o repositório nem para o relatório.

## 2. Agente do Zabbix

### 2.1 Pacotes

```sh
. /etc/os-release && echo "$ID $VERSION_ID"
systemctl list-units --all | grep -i zabbix          # não pode haver agente antigo; se houver, pare o passo 2 e reporte
```

Ubuntu:

```sh
. /etc/os-release
wget -O /tmp/zabbix-release.deb "https://repo.zabbix.com/zabbix/7.0/ubuntu/pool/main/z/zabbix-release/zabbix-release_latest_7.0+ubuntu${VERSION_ID}_all.deb"
dpkg -i /tmp/zabbix-release.deb && apt update
apt install -y zabbix-agent2 zabbix-agent2-plugin-postgresql
zabbix_agent2 -V | head -1                            # 7.0.x
```

- **Debian.** O mesmo, trocando a URL por
  `https://repo.zabbix.com/zabbix/7.0/debian/pool/main/z/zabbix-release/zabbix-release_latest_7.0+debian${VERSION_ID}_all.deb`.
- **Outra distribuição, ou o `wget` der 404** (versão sem pacote): **pare o passo 2** e reporte `ID` e `VERSION_ID`.
- **Versão.** O agente tem de ser 7.0.x, a mesma série do servidor. Não instale 7.2 ou 7.4.
- **Plugins.** O plugin do Docker já vem dentro do `zabbix-agent2`. O do PostgreSQL é o pacote à parte acima.

O agente precisa ler o Docker:

```sh
usermod -aG docker zabbix
```

### 2.2 Configuração

```sh
CONF=/etc/zabbix/zabbix_agent2.conf
cp "$CONF" "$CONF.antes-$(date +%F)"
sed -i -e 's/^Server=.*/Server=187.77.56.125/' \
       -e 's/^ServerActive=/# ServerActive=/' \
       -e 's/^Hostname=.*/Hostname=vps-77/' "$CONF"
grep -E '^(Server|ServerActive|Hostname)=' "$CONF"
```

O último comando tem de mostrar exatamente estas duas linhas, e nenhuma `ServerActive=`:

```
Server=187.77.56.125
Hostname=vps-77
```

O que cada linha faz:

- **`Server`.** Diz quem pode perguntar ao agente. Ele recusa qualquer outro endereço, mesmo que a porta esteja
  aberta.
- **`ServerActive` comentado.** O agente fica só passivo e não tenta enviar à porta 10051 da 187, que é fechada. Sem
  isso, o log do agente se enche de erro de conexão.
- **`Hostname`.** Tem de ser igual ao nome do host no Zabbix: `vps-77`.

```sh
systemctl enable zabbix-agent2 && systemctl restart zabbix-agent2
systemctl is-active zabbix-agent2                                   # active
ss -ltnp | grep 10050                                               # zabbix_agent2 escutando
sudo -u zabbix zabbix_agent2 -t docker.ping 2>/dev/null | tail -1   # [s|1]: o usuário zabbix lê o Docker
```

O `docker.ping` precisa dar `1`. Se der `0` ou erro de permissão:

- confira `id zabbix`: o grupo `docker` precisa aparecer;
- rode `systemctl restart zabbix-agent2`;
- repita o teste.

### 2.3 Firewall: porta 10050 só para a 187

```sh
ufw status | head -1
```

**Se mostrar `Status: active`:**

```sh
ufw allow from 187.77.56.125 to any port 10050 proto tcp comment 'Zabbix server 187'
ufw status | grep 10050          # ALLOW de 187.77.56.125
```

**Se o ufw estiver inativo ou não existir:** não crie regra. A porta 10050 fica acessível pela rede, mas o agente só
responde à 187 (`Server=` do 2.2). Não ligue o ufw por conta própria: ligar o firewall numa máquina de produção pode
cortar o acesso aos sites.

**Firewall do provedor.** A hospedagem pode ter um firewall próprio no painel da VPS (Hostinger: VPS → Firewall). Se
houver um ativo, acrescente lá: TCP 10050, origem `187.77.56.125`.

## 3. Banco DW: usuário de monitoramento

### 3.1 Onde está o banco

```sh
ss -ltnp | grep -E ':5432|:54320'
docker ps --format '{{.Names}} {{.Ports}}' | grep -E '5432'
```

O DW é visto de fora na porta **54320**. Anote:

- se é container: o nome do container (ex.: `dw-postgres`) e a porta publicada (`0.0.0.0:54320->5432/tcp`);
- se é PostgreSQL instalado no sistema: a porta em que ele escuta.

O agente está no sistema e conecta em `tcp://localhost:54320`. É o valor já cadastrado no Zabbix. Só muda se o banco
não escuta na 54320 do host (ex.: nativo em `127.0.0.1:5432`): aí anote a porta para o passo 4.2.

### 3.2 Criar o usuário `zbx_monitor`

A senha é gerada na hora e aparece **uma vez**. Ela vai direto para a macro secreta do passo 4.2. O comando pode ser
repetido: se o usuário já existir, só troca a senha.

Banco em container (troque `<container do DW>` pelo nome do 3.1):

```sh
PW=$(openssl rand -hex 20)
docker exec -i <container do DW> sh -c 'psql -v ON_ERROR_STOP=1 -U "${POSTGRES_USER:-postgres}" -d postgres' <<SQL
SELECT 'CREATE ROLE zbx_monitor LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'zbx_monitor')\gexec
ALTER ROLE zbx_monitor LOGIN PASSWORD '$PW';
GRANT pg_monitor TO zbx_monitor;
SQL
echo "senha do zbx_monitor: $PW"; unset PW
```

PostgreSQL no sistema: o mesmo bloco, trocando a linha do `docker exec` por
`sudo -u postgres psql -v ON_ERROR_STOP=1 -p <porta do 3.1> -d postgres <<SQL`.

- **`pg_monitor`.** É o papel do próprio PostgreSQL feito para monitoramento. Lê estatísticas (`pg_stat_*`), não lê as
  tabelas de dados e não altera nada.
- **A senha.** Guarde só até colá-la no 4.2. Depois limpe a tela (`clear`). Não grave em arquivo.
- **"database postgres does not exist".** Troque `-d postgres` por um banco que exista (lista com `psql -l`). Anote o
  nome: ele vai na macro `{$PG.DATABASE}` do 4.2.

## 4. Ativar os hosts no Zabbix (web)

Menus do Zabbix 7.0 em português. Precisa de um login com permissão de administrador no Zabbix.

### 4.1 Host `vps-77`

**Coleta de dados → Hosts → vps-77**. Confira os campos e clique em **Ativar** (ou marque "Ativado" e Atualizar):

| Campo | Valor (já cadastrado) |
|---|---|
| Nome do host | `vps-77` |
| Nome visível | `VPS 77` |
| Grupos | `2D · VPS` |
| Templates | `Linux by Zabbix agent` e `Docker by Zabbix agent 2` |
| Interface | Agente, IP `77.37.126.180`, porta `10050`, conectar a **IP** |

Em até 5 minutos, em **Monitoramento → Hosts**, o `vps-77` tem de mostrar o ícone **ZBX verde**. Em **Dados recentes**
aparecem itens do Linux (CPU utilization, Memory utilization, `/`: Space utilization) e do Docker (os containers
descobertos).

Se o ZBX ficar vermelho, a mensagem ao passar o mouse diz o motivo:

- **"timed out".** Um firewall bloqueia a 187: o ufw (2.3) ou o do provedor (2.3).
- **"connection refused".** O agente está parado (`systemctl status zabbix-agent2`).
- **"rejected" ou "not allowed".** O `Server=` do 2.2 está errado.
- **Para ver o motivo pelo lado do agente:** `tail -20 /var/log/zabbix/zabbix_agent2.log`.

### 4.2 Host `pg-dw`

**Coleta de dados → Hosts → pg-dw → Macros (do host)**:

| Macro | Valor |
|---|---|
| `{$PG.CONNSTRING.AGENT2}` | já está `tcp://localhost:54320`; troque só se o 3.1 mostrou outra porta |
| `{$PG.USER}` | já está `zbx_monitor` |
| `{$PG.PASSWORD}` | **criar**: a senha do 3.2, tipo **Texto secreto** |
| `{$PG.DATABASE}` | criar **só** se no 3.2 o banco `postgres` não existia: o nome usado lá |

Atualizar e **Ativar** o host.

O banco tem um host próprio para os itens `pgsql.*` não se misturarem com os da máquina. O agente que responde é o
mesmo: a interface é `77.37.126.180:10050`.

Em até 2 minutos, em **Dados recentes → pg-dw**, o item **Ping** (`pgsql.ping`) tem de dar `1`. Se der `0` ou "não
suportado", a mensagem do item diz o motivo:

- **"password authentication failed".** A macro `{$PG.PASSWORD}` não bate. Repita o 3.2 e cole a senha nova.
- **"no pg_hba.conf entry for host ...".** O banco recusa a conexão local. Reporte a mensagem inteira e não altere o
  `pg_hba.conf`.
- **"connection refused".** A porta no `{$PG.CONNSTRING.AGENT2}` está errada. Confira o 3.1.
- **"unknown metrics" ou "plugin".** O pacote `zabbix-agent2-plugin-postgresql` não está instalado (2.1). Instale e
  rode `systemctl restart zabbix-agent2`.

## 5. Coletores de log

### 5.1 Rodar na mão, duas vezes

O coletor fala com a API pelo site do Zabbix na 187. O endereço padrão dele, `127.0.0.1:8080`, só vale dentro da 187,
por isso a variável `ZABBIX_URL`:

```sh
cd /PRODUCAO/2d-hubble
export ZABBIX_URL=http://187.77.56.125:6710/api_jsonrpc.php
for p in price metabase minio raptor p578 darj book-tevah acessos; do python3 coletor.py $p; echo "$p: código $?"; done
sleep 60
for p in price metabase minio raptor p578 darj book-tevah acessos; do python3 coletor.py $p; echo "$p: código $?"; done
```

O que esperar:

- **Primeira volta.** É normal "valor(es) para reenviar: Item is not in configuration cache". Os itens acabaram de ser
  criados; os valores vão na rodada seguinte.
- **Segunda volta.** Todos devem dar `código 0`.
- **`código 2`.** O Zabbix está inalcançável ou recusou o token. **Pare** o passo 5 e reporte a mensagem.
- **"No permissions" ao criar item.** O usuário da API não pode escrever no `vps-77` ou num host de produto. Reporte o
  host: o Erick ajusta a permissão.
- **`código 1` com "nenhum container" num produto.** O nome dos containers dele não contém o padrão esperado:
  - Price: `price`
  - Metabase: `metabase`
  - MinIO: `minio`
  - Raptor: `raptor`
  - 578: `578`
  - Controle DARJ: `darj`
  - Book Tevah: `book` ou `tevah`
  - 2D Acessos: `acessos`

  Siga e anote o produto e os nomes reais (`docker ps --format '{{.Names}}'`).
- **Linha `sem produto: ...`.** Cada rodada imprime os containers da 77 que nenhum produto pegou. **Copie uma dessas
  linhas no relatório**: o Erick decide a que produto cada um pertence.

### 5.2 Cron

```sh
crontab -l > /PRODUCAO/2d-lens-monitor/crontab-antes-$(date +%F-%H%M).txt 2>/dev/null
{ crontab -l 2>/dev/null | grep -v -e 'coletor.py' -e '^ZABBIX_URL='; cat <<'EOF'
ZABBIX_URL=http://187.77.56.125:6710/api_jsonrpc.php
*/5  * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py price      >> /PRODUCAO/2d-lens-monitor/coletor-price.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py metabase   >> /PRODUCAO/2d-lens-monitor/coletor-metabase.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py minio      >> /PRODUCAO/2d-lens-monitor/coletor-minio.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py raptor     >> /PRODUCAO/2d-lens-monitor/coletor-raptor.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py p578       >> /PRODUCAO/2d-lens-monitor/coletor-p578.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py darj       >> /PRODUCAO/2d-lens-monitor/coletor-darj.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py book-tevah >> /PRODUCAO/2d-lens-monitor/coletor-book-tevah.log 2>&1
*/30 * * * * cd /PRODUCAO/2d-hubble && python3 coletor.py acessos    >> /PRODUCAO/2d-lens-monitor/coletor-acessos.log 2>&1
EOF
} | crontab -
crontab -l | grep -c 'coletor.py'      # precisa dar 8
crontab -l | grep '^ZABBIX_URL='       # a linha da 187
```

- **`ZABBIX_URL=`.** A linha no topo do crontab vale para todas as linhas abaixo dela.
- **Usuário do cron.** Precisa rodar `docker logs` sem `sudo`: root ou alguém do grupo `docker`.
- **Produto que deu `código 1`.** Deixe a linha dele no cron mesmo assim e anote. Quando o Erick ajustar o padrão do
  nome, um `git pull` resolve.

## 6. Conferir depois de 30 minutos

```sh
systemctl is-active zabbix-agent2                        # active
tail -3 /PRODUCAO/2d-lens-monitor/coletor-*.log          # sem erro repetido
```

No Zabbix:

- **Monitoramento → Hosts**: `vps-77` e `pg-dw` com ZBX verde.
- **Dados recentes → vps-77**: com valor em:
  - CPU utilization, Memory utilization, `/`: Space utilization;
  - os containers do Docker;
  - `app.log.rodada["price"]` e os dos outros produtos.
- **Dados recentes → pg-dw**: Ping = 1; conexões e tamanho dos bancos com valor.
- **Dados recentes → 2d-price** (e os outros produtos da 77): `app.log.erros`, `produto.cpu` e `produto.memoria` com
  valor. `produto.*` leva até 10 minutos depois de o Docker do `vps-77` descobrir os containers.
- **Monitoramento → Problemas**: nenhum problema de agente indisponível no `vps-77` ou no `pg-dw`.
- **Coleta de dados → Hosts → vps-77 → Itens**, filtro "Não suportado": anote quantos e as chaves.

---

## Relatório para o Erick

Mandar, em poucas linhas, **só o que não deu certo e por quê** (passo e mensagem de erro), mais:

- a linha **`sem produto: ...`** do passo 5.1;
- o nome real dos containers de produto que deram `código 1`.

Se tudo deu certo, mande "77 ok" e a linha `sem produto`. Não mandar token nem senha.
