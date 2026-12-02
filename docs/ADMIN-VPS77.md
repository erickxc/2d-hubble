# VPS 77: agente do Zabbix, banco DW e coletores de log

Prompt para o admin da VPS 77 rodar no Claude Code dele, na própria VPS (02/12/2026). As decisões já estão tomadas:
execute os passos em ordem, sem pedir confirmação. Um passo que falhar não impede os outros: anote e siga. No fim,
informe em poucas linhas **só o que não deu certo e por quê**.

O passo 2.2 é feito **na VPS 187** (firewall da porta 10051); se o admin da 77 não tiver acesso a ela, mande o 2.2 ao
admin da 187. Rode este documento **depois** do [ADMIN-VPS187.md](ADMIN-VPS187.md): ele ajusta o template "2D · VPS"
que a 77 também usa.

---

## Contexto

- O Zabbix da 2D roda na VPS 187 (`187.77.56.125`, web em `http://187.77.56.125:6710`). A VPS 77 (`77.37.126.180`)
  hoje só é vista de fora pelas sondas dos sites: nenhuma métrica da máquina, dos containers ou do banco DW.
- Depois deste documento a 77 terá:
  - **Agente** `zabbix-agent2` 7.0 instalado no sistema (não em container): CPU, memória, disco, rede e processos pelo
    template **Linux by Zabbix agent active**; containers pelo template **2D · VPS** (que inclui o Docker).
  - **Banco DW** (PostgreSQL na porta 54320) pelo template **PostgreSQL by Zabbix agent 2**.
  - **Coletores de log** (`coletor.py`) dos produtos da 77: Price, Metabase, MinIO, Raptor, 578, Controle DARJ,
    Book Tevah e 2D Acessos.
- Comunicação nos dois sentidos, as duas só entre as duas VPS:
  - **187 → 77, porta 10050** (passivo): o servidor pergunta ao agente (itens do Docker e do 2D · VPS).
  - **77 → 187, porta 10051** (ativo): o agente envia (itens do Linux active) e o coletor fala com a API web
    (porta 6710, já aberta).
- Menus do Zabbix 7.0 em português.

## Não tocar

- Containers de produto e o banco DW: não parar, não reiniciar, não recriar.
- Configuração do PostgreSQL (`postgresql.conf`, `pg_hba.conf`): não alterar. Só criar o usuário do passo 3.3.
- Firewall: só acrescentar as regras deste documento; não apagar regra existente nem desligar o firewall.
- Senhas: geradas na hora (passo 3.3), coladas só na macro secreta do Zabbix. O token da API fica só no arquivo do
  passo 4. Nada disso vai para outro arquivo nem para o relatório.

---

## 1. Instalar o agente

### 1.1 Pacotes

```sh
. /etc/os-release && echo "$ID $VERSION_ID"
```

Ubuntu:

```sh
. /etc/os-release
wget -O /tmp/zabbix-release.deb "https://repo.zabbix.com/zabbix/7.0/ubuntu/pool/main/z/zabbix-release/zabbix-release_latest_7.0+ubuntu${VERSION_ID}_all.deb"
dpkg -i /tmp/zabbix-release.deb && apt update
apt install -y zabbix-agent2 zabbix-agent2-plugin-postgresql
```

Debian: o mesmo, trocando a URL por
`https://repo.zabbix.com/zabbix/7.0/debian/pool/main/z/zabbix-release/zabbix-release_latest_7.0+debian${VERSION_ID}_all.deb`.
Outra distribuição, ou o `wget` der 404 (versão sem pacote): pare o passo 1 e reporte `ID` e `VERSION_ID`.

O plugin do Docker já vem dentro do `zabbix-agent2`; o do PostgreSQL é o pacote à parte acima. O agente precisa ler o
Docker:

```sh
usermod -aG docker zabbix
```

### 1.2 Configuração

```sh
CONF=/etc/zabbix/zabbix_agent2.conf
cp "$CONF" "$CONF.antes-$(date +%F)"
sed -i -e 's/^Server=.*/Server=187.77.56.125/' \
       -e 's/^ServerActive=.*/ServerActive=187.77.56.125:10051/' \
       -e 's/^Hostname=.*/Hostname=vps-77/' "$CONF"
grep -q '^HostMetadata=' "$CONF" && sed -i 's/^HostMetadata=.*/HostMetadata=2d-vps/' "$CONF" || echo 'HostMetadata=2d-vps' >> "$CONF"
grep -E '^(Server|ServerActive|Hostname|HostMetadata)=' "$CONF"
```

O último comando tem de mostrar exatamente as quatro linhas:

```
Server=187.77.56.125
ServerActive=187.77.56.125:10051
Hostname=vps-77
HostMetadata=2d-vps
```

- `Server`: quem pode perguntar ao agente (o servidor da 187).
- `ServerActive`: para onde o agente envia os itens ativos.
- `Hostname`: tem de ser igual ao nome do host no Zabbix (`vps-77`, passo 3.1), senão os itens ativos são recusados.

```sh
systemctl enable zabbix-agent2 && systemctl restart zabbix-agent2
systemctl is-active zabbix-agent2                         # active
zabbix_agent2 -t docker.ping 2>/dev/null | tail -1        # [s|1]: o agente lê o Docker
```

`docker.ping` com `0` ou erro de permissão: o `usermod` do 1.1 só vale depois do `restart`; reinicie de novo e repita.

## 2. Firewall

### 2.1 Na VPS 77: porta 10050 só para a 187

```sh
ufw status | head -1
```

Se mostrar `Status: active`:

```sh
ufw allow from 187.77.56.125 to any port 10050 proto tcp comment 'Zabbix server 187'
ufw status | grep 10050
```

Se o ufw estiver inativo ou não existir:

```sh
iptables -I INPUT -p tcp --dport 10050 -j DROP
iptables -I INPUT -p tcp --dport 10050 -s 187.77.56.125 -j ACCEPT
apt install -y iptables-persistent && netfilter-persistent save
iptables -S INPUT | grep 10050          # ACCEPT da 187 antes do DROP
```

O agente roda no sistema (não em container), então o ufw/iptables vale para ele normalmente.

### 2.2 Na VPS 187: porta 10051 só para a 77

**Este passo roda na VPS 187.** O servidor do Zabbix roda em container; porta publicada pelo Docker passa por fora do
ufw, por isso a regra vai na cadeia `DOCKER-USER`.

Primeiro veja se a porta já está publicada:

```sh
docker ps --format '{{.Names}} {{.Ports}}' | grep 10051
```

Regras (antes de publicar, para a porta nunca ficar aberta a todos):

```sh
EXT=$(ip route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
iptables -I DOCKER-USER -i "$EXT" -p tcp -m conntrack --ctorigdstport 10051 --ctdir ORIGINAL -j DROP
iptables -I DOCKER-USER -i "$EXT" -p tcp -m conntrack --ctorigdstport 10051 --ctdir ORIGINAL -s 77.37.126.180 -j ACCEPT
apt install -y iptables-persistent && netfilter-persistent save
iptables -S DOCKER-USER | grep 10051     # ACCEPT da 77 antes do DROP
```

- `--ctorigdstport` olha a porta original (antes do Docker redirecionar para o container), por isso a regra pega a
  10051 mesmo depois do NAT.
- `-i "$EXT"` limita à placa de rede externa: o tráfego entre containers não passa pela regra.

Se o `grep 10051` do começo não mostrou `0.0.0.0:10051->10051/tcp`, publique a porta: no compose do Zabbix
(a pasta sai de `docker inspect zabbix-2d-zabbix-server-1 --format '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}'`;
se o container tiver outro nome, ache com `docker ps | grep -i server`), no serviço do servidor, acrescente

```yaml
    ports:
      - "10051:10051"
```

(se já houver `ports:`, só acrescente a linha). Cópia do arquivo antes, `docker compose config -q` sem erro, e
recrie **só** o servidor: `docker compose up -d <serviço do servidor>`. O Zabbix fica fora uns segundos.

Teste, **da VPS 77**:

```sh
timeout 5 bash -c '</dev/tcp/187.77.56.125/10051' && echo aberta || echo fechada      # aberta
```

## 3. No Zabbix (web)

### 3.1 Host `vps-77`

**O host `vps-77` já existe** (criado em 02/12/2026, **desativado**, só com o template `2D · VPS`, para não abrir
alerta de agente indisponível antes da instalação). Depois de instalar o agente (passo 1) e de o admin da 187 ter feito
o passo 4 do ADMIN-VPS187 (sem isso o Zabbix recusa o template do Linux por chaves repetidas): em **Coleta de dados →
Hosts → vps-77**, acrescente o template `Linux by Zabbix agent active`, confira os campos abaixo e **ative** o host.
Os campos, para conferência:

| Campo | Valor |
|---|---|
| Nome do host | `vps-77` |
| Nome visível | `VPS 77` |
| Grupos | `2D · VPS` |
| Templates | `2D · VPS` e `Linux by Zabbix agent active` |
| Interface | Agente, IP `77.37.126.180`, porta `10050`, conectar a **IP** |

Em **Itens** do `vps-77`, **desativar** os dois de disco que vêm do 2D · VPS: `vfs.fs.size[/hostfs,pused]` e
`vfs.fs.size[/hostfs,free]`. Eles servem ao agente em container da 187 (que vê a máquina em `/hostfs`); aqui o agente
está no sistema e o Linux active já descobre os discos de verdade (`/`, `/boot`…).

Em 5 minutos, em **Monitoramento → Hosts**, o `vps-77` tem de mostrar o ícone **ZBX verde** (passivo ok) e, em
**Dados recentes**, itens do Linux (CPU utilization, Memory utilization) e do Docker (containers descobertos) com valor.

- ZBX vermelho "connection refused/timed out": firewall da 77 (2.1) ou agente parado.
- Itens do Linux sem valor e ZBX verde: os ativos não chegam; confira o 2.2 e o `Hostname=vps-77` do 1.2. O log do
  agente diz o motivo: `tail -20 /var/log/zabbix/zabbix_agent2.log`.

### 3.2 Onde está o banco DW

```sh
ss -ltnp | grep -E ':5432|:54320'
docker ps --format '{{.Names}} {{.Ports}}' | grep -E '5432'
```

O DW é visto de fora na porta **54320**. Anote:

- se é container: o nome do container (ex.: `dw-postgres`), e a porta publicada no host (`0.0.0.0:54320->5432/tcp`);
- se é PostgreSQL nativo: a porta em que escuta.

A conexão do agente (que está no sistema) é `tcp://localhost:54320` nos dois casos, se a porta 54320 aparecer no `ss`.
Se o banco só escuta em outro endereço (ex.: `127.0.0.1:5432` nativo), use essa porta.

### 3.3 Usuário `zbx_monitor` no DW

A senha é gerada na hora, aparece **uma vez** e vai direto para a macro secreta do 3.4. O comando pode ser repetido:
se o usuário já existir, só troca a senha.

Banco em container (troque `<container do DW>` pelo nome do 3.2):

```sh
PW=$(openssl rand -hex 20)
docker exec -i <container do DW> sh -c 'psql -v ON_ERROR_STOP=1 -U "${POSTGRES_USER:-postgres}" -d postgres' <<SQL
SELECT 'CREATE ROLE zbx_monitor LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'zbx_monitor')\gexec
ALTER ROLE zbx_monitor LOGIN PASSWORD '$PW';
GRANT pg_monitor TO zbx_monitor;
SQL
echo "senha do zbx_monitor: $PW"; unset PW
```

PostgreSQL nativo: o mesmo bloco, trocando a linha do `docker exec` por
`sudo -u postgres psql -v ON_ERROR_STOP=1 -p <porta do 3.2> -d postgres <<SQL`.

- `pg_monitor` é o papel do próprio PostgreSQL para monitoramento: lê estatísticas, não lê nem altera dados.
- Anote a senha só até colá-la no 3.4; depois `clear`. Não grave em arquivo.
- "database postgres does not exist": troque `-d postgres` por um banco que exista (lista com `psql -l`).

### 3.4 Host `pg-dw`

**O host `pg-dw` já existe** (criado em 02/12/2026, **desativado**, com o template e as macros de conexão e usuário).
Falta: em **Coleta de dados → Hosts → pg-dw → Macros**, criar `{$PG.PASSWORD}` do tipo **Texto secreto** com a senha
do 3.3, conferir a porta em `{$PG.CONNSTRING.AGENT2}` (3.2) e **ativar** o host. Os campos, para conferência:

| Campo | Valor |
|---|---|
| Nome do host | `pg-dw` |
| Nome visível | `Banco DW (77)` |
| Grupos | `2D · VPS` |
| Interface | Agente, IP `77.37.126.180`, porta `10050`, conectar a **IP** |
| Template | `PostgreSQL by Zabbix agent 2` |
| Macro `{$PG.CONNSTRING.AGENT2}` | `tcp://localhost:54320` (ou a porta do 3.2) |
| Macro `{$PG.USER}` | `zbx_monitor` |
| Macro `{$PG.PASSWORD}` | a senha do 3.3, tipo **Texto secreto** |

O banco ganha um host próprio para os itens `pgsql.*` não se misturarem com os da máquina. Em até 2 minutos, em
**Dados recentes → pg-dw**, o item **Ping** (`pgsql.ping`) tem de dar `1`.

- "password authentication failed": macro `{$PG.PASSWORD}` não bate; repita o 3.3 e cole a nova.
- "no pg_hba.conf entry for host 127.0.0.1" (ou `172.x`): o banco recusa a conexão local; reporte a mensagem inteira
  (não altere o `pg_hba.conf`).
- "connection refused": porta errada no `{$PG.CONNSTRING.AGENT2}`; confira o 3.2.

## 4. Repositório e token dos coletores

```sh
mkdir -p /PRODUCAO
git clone https://github.com/erickxc/2d-hubble.git /PRODUCAO/2d-hubble   # se já existir: cd ... && git pull
python3 --version                                          # 3.8 ou maior
python3 /PRODUCAO/2d-hubble/coletor.py --teste    # precisa imprimir: ok
```

O repositório é privado: se o clone pedir login, use um token pessoal do GitHub com leitura. Sem acesso, pare os
passos 4 e 5 e reporte.

O coletor usa o mesmo usuário de API do coletor da 187. Copie o token de lá (sem exibir na tela):

```sh
mkdir -p /PRODUCAO/2d-lens-monitor
scp root@187.77.56.125:/PRODUCAO/2d-lens-monitor/zabbix-token.txt /PRODUCAO/2d-lens-monitor/zabbix-token.txt
chmod 600 /PRODUCAO/2d-lens-monitor/zabbix-token.txt
```

Sem acesso SSH da 77 para a 187: peça o arquivo ao admin da 187 por um canal privado e grave no mesmo caminho, com
`chmod 600`. Nunca no repositório, nunca no relatório.

## 5. Coletores no cron

### 5.1 Rodar na mão, duas vezes

O coletor fala com a API pela porta web da 187 (o padrão dele é `127.0.0.1:8080`, que só vale dentro da 187):

```sh
cd /PRODUCAO/2d-hubble
export ZABBIX_URL=http://187.77.56.125:6710/api_jsonrpc.php
for p in price metabase minio raptor p578 darj book-tevah acessos; do python3 coletor.py $p; echo "$p: código $?"; done
sleep 60
for p in price metabase minio raptor p578 darj book-tevah acessos; do python3 coletor.py $p; echo "$p: código $?"; done
```

- Na **primeira** volta é normal "valor(es) para reenviar: Item is not in configuration cache" (itens novos).
- Na **segunda** volta, todos devem dar `código 0`.
- `código 2` (Zabbix inalcançável ou token recusado): pare e reporte a mensagem.
- "No permissions" ao criar item: o usuário da API não pode escrever no `vps-77`. Em **Coleta de dados → Hosts →
  vps-77**, ponha-o também em todos os grupos em que o `vps-187` está e repita.
- `código 1` com "nenhum container" num produto: o nome dos containers dele não contém o padrão esperado (`price`,
  `metabase`, `minio`, `raptor`, `578`, `darj`, `book`/`tevah`, `acessos`). Siga e anote o produto e o nome real
  (`docker ps --format '{{.Names}}'`).
- Cada rodada imprime a mesma linha **`sem produto: ...`**: são os containers da 77 que nenhum produto pega.
  **Copie uma dessas linhas no relatório** (o Erick decide a que produto cada um pertence).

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

A linha `ZABBIX_URL=` no topo do crontab vale para todas as linhas abaixo dela. O usuário do cron precisa rodar
`docker logs` sem `sudo` (root ou grupo `docker`). Produto que deu `código 1`: deixe a linha mesmo assim e anote.

## 6. Gatilhos

### 6.1 Coletor parado (Média)

No `vps-77` → **Gatilhos → Criar gatilho**, gravidade **Média**. O prazo é 3 vezes a frequência do cron:

| Nome | Expressão |
|---|---|
| `Coletor de logs parado: price` | `nodata(/vps-77/app.log.rodada["price"],15m)=1` |
| `Coletor de logs parado: metabase` | `nodata(/vps-77/app.log.rodada["metabase"],90m)=1` |
| `Coletor de logs parado: minio` | `nodata(/vps-77/app.log.rodada["minio"],90m)=1` |
| `Coletor de logs parado: raptor` | `nodata(/vps-77/app.log.rodada["raptor"],90m)=1` |
| `Coletor de logs parado: p578` | `nodata(/vps-77/app.log.rodada["p578"],90m)=1` |
| `Coletor de logs parado: darj` | `nodata(/vps-77/app.log.rodada["darj"],90m)=1` |
| `Coletor de logs parado: book-tevah` | `nodata(/vps-77/app.log.rodada["book-tevah"],90m)=1` |
| `Coletor de logs parado: acessos` | `nodata(/vps-77/app.log.rodada["acessos"],90m)=1` |

### 6.2 Muitos erros nos logs (Média)

**Já feito em 02/12/2026**: o item `app.log.erros` e este gatilho já existem nos 8 hosts abaixo. Só confira.

Em **cada** host abaixo, gatilho `Muitos erros nos logs: {HOST.NAME}`, gravidade **Média** (10 ou mais linhas de erro
somadas em 30 min):

| Host | Expressão |
|---|---|
| `2d-price` | `sum(/2d-price/app.log.erros,30m)>=10` |
| `2d-metabase` | `sum(/2d-metabase/app.log.erros,30m)>=10` |
| `2d-minio` | `sum(/2d-minio/app.log.erros,30m)>=10` |
| `2d-raptor` | `sum(/2d-raptor/app.log.erros,30m)>=10` |
| `2d-578` | `sum(/2d-578/app.log.erros,30m)>=10` |
| `2d-controle-darj-v2` | `sum(/2d-controle-darj-v2/app.log.erros,30m)>=10` |
| `2d-book-tevah` | `sum(/2d-book-tevah/app.log.erros,30m)>=10` |
| `2d-2d-acessos-api` | `sum(/2d-2d-acessos-api/app.log.erros,30m)>=10` |

O item `app.log.erros` só existe depois da primeira rodada do produto (passo 5.1). "Item não existe": anote o host.

Os gatilhos do template do PostgreSQL (`pg-dw`) e do Linux (`vps-77`) ficam como vêm.

## 7. Conferir depois de 30 minutos

```sh
systemctl is-active zabbix-agent2                        # active
tail -3 /PRODUCAO/2d-lens-monitor/coletor-*.log          # sem erro repetido
```

No Zabbix:

- **Monitoramento → Hosts**: `vps-77` e `pg-dw` com ZBX verde.
- **Dados recentes → vps-77**: CPU utilization, Memory utilization, `/`: Space utilization, containers do Docker e
  `app.log.rodada["price"]`… com valor.
- **Dados recentes → pg-dw**: Ping = 1, conexões e tamanho dos bancos com valor.
- **Dados recentes → 2d-price** (e os outros produtos): `app.log.erros`, `produto.cpu`, `produto.memoria` com valor.
- **Monitoramento → Problemas**: nenhum "Coletor de logs parado" nem problema de agente inalcançável no `vps-77`.
- **Coleta de dados → Hosts → vps-77 → Itens**, filtro "Não suportado": anote quantos e as chaves.

---

## Relatório

Mandar ao Erick, em poucas linhas, **só o que não deu certo e por quê** (passo e mensagem de erro), mais a linha
**`sem produto: ...`** do passo 5.1 e o nome real de container de produto que deu `código 1`. Não mandar token nem senha.
