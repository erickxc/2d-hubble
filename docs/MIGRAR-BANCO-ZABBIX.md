# Migrar o banco do Zabbix para o DW da 2D

Prompt para o admin da VPS 187 rodar no Claude Code dele, na própria VPS. As decisões já estão tomadas: execute os
passos em ordem, sem pedir confirmação. No fim, informe em poucas linhas **só o que não deu certo e por quê**.

---

## Contexto e decisões

- O Zabbix **continua na VPS 187**, em Docker (containers `postgres`, `zabbix-server`, `zabbix-web`, `zabbix-agent`).
- Hoje todo o histórico (hosts, itens, valores, painéis, usuários, tokens) está no banco `zabbix` do container
  `postgres`, no volume `zabbix-db`. Esse container será **aposentado**.
- O banco do Zabbix passa a ser o **DW da 2D**: servidor `77.37.126.180`, porta `54320`, banco `DW_PLATAFORMA`, em um
  **schema próprio chamado `zabbix`**. As tabelas do Zabbix ficam todas nesse schema, à parte das tabelas do DW.
- O usuário `zabbix` do Postgres só enxerga o schema `zabbix`; não tem acesso a nenhuma outra tabela do DW.
- A VPS 77 é o próprio servidor do DW. Os dados da 77 chegam ao Zabbix da 187 (agente e coletores) e o Zabbix grava
  tudo no DW.
- Ninguém cria tabela à mão: tabelas e dados vêm do banco atual. Nada pode se perder.

## Preencher antes de rodar

| Campo | Valor |
|---|---|
| Usuário administrador do Postgres do DW, só para criar o schema e o usuário (`DW_ADMIN`) | |

Se estiver vazio, faça só os passos 1 a 3 (levantamento e cópia de segurança) e pare.

Variáveis usadas abaixo: `DW_HOST=77.37.126.180`, `DW_PORTA=54320`, `DW_BANCO=DW_PLATAFORMA`.

## Não tocar

- Tabelas e schemas do DW que não sejam o `zabbix`: não ler, não alterar, não apagar.
- Containers de produto (Lens, Apura, Pregão, Baixar XML, Hub, Alcance, Harmonização, Opti Web): não parar nem reiniciar.
- **Nunca** rodar `docker compose down -v`, `docker volume rm` ou `docker volume prune`: apagariam o banco atual, que é a
  garantia de volta.
- Não apagar o container `postgres` antigo nem o volume `zabbix-db` (passo 10).
- Não mexer no cron dos coletores.

---

## 1. Levantar o Zabbix que está rodando

O compose do repositório do Lens (`monitoramento/docker-compose.yml`) pode estar diferente do que roda na VPS. Valem os
valores reais:

```bash
docker ps --format '{{.Names}}\t{{.Image}}\t{{.Ports}}' | grep -i -E 'zabbix|postgres'
# pasta e nome do projeto do compose:
docker inspect <container do zabbix-server> --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}} {{index .Config.Labels "com.docker.compose.project"}}'
# usuário, senha e banco usados hoje:
docker inspect <container do zabbix-server> --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -E '^(DB_|POSTGRES_)'
# volume do banco:
docker inspect <container do postgres> --format '{{range .Mounts}}{{.Name}} -> {{.Destination}}{{println}}{{end}}'
```

Anote: pasta do compose, nome do projeto, nomes dos 4 containers, nome do volume, usuário/senha/banco atuais.
Daqui em diante, `$PG_ANTIGO` é o nome do container `postgres` e todos os comandos `docker compose` rodam **na pasta do
compose e com o mesmo nome de projeto** (`-p <projeto>`).

Se a VPS não tiver `psql`/`pg_restore`, use o cliente em container:
`docker run --rm -i postgres:16-alpine psql ...` (vale para todos os comandos contra o DW abaixo).

## 2. Medir o banco atual e o DW

```bash
docker exec $PG_ANTIGO psql -U zabbix -d zabbix -At -c "select version();"
docker exec $PG_ANTIGO psql -U zabbix -d zabbix -At -c "select pg_size_pretty(pg_database_size('zabbix'));"
docker exec $PG_ANTIGO psql -U zabbix -d zabbix -At -c "select extname from pg_extension;"
psql -h $DW_HOST -p $DW_PORTA -U $DW_ADMIN -d $DW_BANCO -At -c "select version();"
psql -h $DW_HOST -p $DW_PORTA -U $DW_ADMIN -d $DW_BANCO -At -c "select 1 from pg_namespace where nspname='zabbix';"
psql -h $DW_HOST -p $DW_PORTA -U $DW_ADMIN -d $DW_BANCO -At -c "show ssl;"
```

Pare e reporte se:
- a versão do Postgres do DW for **menor** que a do container (hoje 16) ou não suportada pelo Zabbix 7.0;
- aparecer `timescaledb` no banco atual (o DW precisaria da mesma extensão);
- já existir um schema `zabbix` no DW (não sobrescrever);
- o DW não tiver espaço livre de pelo menos 2x o tamanho do banco atual.

Se `show ssl` der `off`, siga sem SSL, mas reporte: a conexão 187 → DW passa pela internet.

## 3. Cópia de segurança (com o Zabbix ainda rodando)

```bash
mkdir -p /PRODUCAO/backup-zabbix && chmod 700 /PRODUCAO/backup-zabbix
docker exec $PG_ANTIGO pg_dump -U zabbix -d zabbix -Fc > /PRODUCAO/backup-zabbix/zabbix-antes-$(date +%F-%H%M).dump
docker exec -i $PG_ANTIGO pg_restore -l < /PRODUCAO/backup-zabbix/zabbix-antes-*.dump | head   # lista o conteúdo, sem erro
```

Anote quanto tempo o dump levou: é o tempo aproximado que o Zabbix vai ficar parado.

## 4. Preparar o DW: usuário e schema `zabbix`

Gerar uma senha forte (`openssl rand -base64 32`) e rodar como `DW_ADMIN`:

```sql
CREATE ROLE zabbix LOGIN PASSWORD '<senha gerada>';
CREATE SCHEMA zabbix AUTHORIZATION zabbix;
GRANT CONNECT ON DATABASE "DW_PLATAFORMA" TO zabbix;
REVOKE ALL ON SCHEMA public FROM zabbix;
ALTER ROLE zabbix IN DATABASE "DW_PLATAFORMA" SET search_path = zabbix;
```

Conferir que o usuário `zabbix` não enxerga o resto do DW (deve listar só `zabbix`):

```bash
psql "postgresql://zabbix:<senha>@$DW_HOST:$DW_PORTA/$DW_BANCO" -At -c \
  "select distinct table_schema from information_schema.tables where table_schema not in ('pg_catalog','information_schema');"
```

Se aparecer outro schema, é porque ele tem permissão herdada (ex.: `PUBLIC`): reporte, não siga.

**Acesso da 187 ao DW:** no firewall do DW (e no `pg_hba.conf`), a porta `54320` liberada para o usuário `zabbix`
**só a partir do IP da 187** (`187.77.56.125`), com `hostssl` se o SSL estiver ligado. Teste de dentro da rede do compose:

```bash
docker run --rm --network <rede do compose> postgres:16-alpine \
  psql "postgresql://zabbix:<senha>@$DW_HOST:$DW_PORTA/$DW_BANCO?sslmode=require" -At -c "select 1;"
```

(Sem SSL no DW: `sslmode=disable`.) Precisa imprimir `1` antes de seguir.

## 5. Parar o Zabbix (só o servidor e a tela)

Fazer em horário de pouco uso. Até o passo 9, o Zabbix fica sem coletar. Os coletores de log recuperam o período sozinhos
quando ele voltar (pendentes por 1 h, logs por até 6 h); as sondas de site e as métricas dos containers ficam com um
buraco do tamanho da parada.

```bash
docker compose -p <projeto> stop zabbix-server zabbix-web
```

O container `postgres` antigo **continua ligado**.

## 6. Dump final, já no schema `zabbix`, e restauração no DW

No banco atual as tabelas estão no schema `public`. Para chegarem ao DW dentro do schema `zabbix`, a troca de nome é
feita numa **cópia temporária** dentro do container antigo; o banco `zabbix` original não é alterado.

```bash
F=/PRODUCAO/backup-zabbix/zabbix-final-$(date +%F-%H%M).dump
# 1) dump final (servidor parado: nada mais é gravado)
docker exec $PG_ANTIGO pg_dump -U zabbix -d zabbix -Fc > $F
# 2) cópia temporária com o schema renomeado
docker exec $PG_ANTIGO createdb -U zabbix zabbix_migracao
docker exec -i $PG_ANTIGO pg_restore -U zabbix -d zabbix_migracao --no-owner < $F
docker exec $PG_ANTIGO psql -U zabbix -d zabbix_migracao -c "ALTER SCHEMA public RENAME TO zabbix;"
G=/PRODUCAO/backup-zabbix/zabbix-schema-zabbix-$(date +%F-%H%M).dump
docker exec $PG_ANTIGO pg_dump -U zabbix -d zabbix_migracao -n zabbix -Fc > $G
# 3) restaurar no DW, dentro do schema zabbix já criado
pg_restore -h $DW_HOST -p $DW_PORTA -U zabbix -d $DW_BANCO --no-owner --no-acl -j 4 $G
```

O `pg_restore` vai avisar que o schema `zabbix` já existe; esse aviso é esperado. Qualquer outro erro: pare, siga
**Voltar atrás** e reporte.

## 7. Conferir que nada se perdeu

A mesma contagem nos dois bancos; os números precisam ser **iguais**:

```bash
Q="select 'hosts',count(*) from hosts union all select 'items',count(*) from items
union all select 'history',count(*) from history union all select 'history_uint',count(*) from history_uint
union all select 'history_str',count(*) from history_str union all select 'history_text',count(*) from history_text
union all select 'history_log',count(*) from history_log union all select 'trends',count(*) from trends
union all select 'trends_uint',count(*) from trends_uint union all select 'events',count(*) from events
union all select 'dashboard',count(*) from dashboard union all select 'users',count(*) from users
union all select 'token',count(*) from token union all select 'max_clock',max(clock) from history;"
docker exec $PG_ANTIGO psql -U zabbix -d zabbix -At -c "$Q" > /tmp/antigo.txt
psql "postgresql://zabbix:<senha>@$DW_HOST:$DW_PORTA/$DW_BANCO" -At -c "$Q" > /tmp/novo.txt   # search_path = zabbix
diff /tmp/antigo.txt /tmp/novo.txt && echo IGUAL
```

Sem `IGUAL`: não seguir; **Voltar atrás** e reportar a diferença.

Depois de `IGUAL`, apagar só a cópia temporária: `docker exec $PG_ANTIGO dropdb -U zabbix zabbix_migracao`.

## 8. Apontar o Zabbix para o DW

Antes de editar: `cp docker-compose.yml docker-compose.yml.antes-migracao`.

No compose da VPS, nos serviços `zabbix-server` e `zabbix-web`:

- `DB_SERVER_HOST: 77.37.126.180`, `DB_SERVER_PORT: 54320`, `DB_SERVER_SCHEMA: zabbix`, `POSTGRES_DB: DW_PLATAFORMA`,
  `POSTGRES_USER: zabbix`, `POSTGRES_PASSWORD: ${ZBX_DB_SENHA}`;
- com SSL no DW: `ZBX_DBTLSCONNECT: required` no `zabbix-server` e `ZBX_DB_ENCRYPTION: "true"` no `zabbix-web`;
- tirar `postgres` do `depends_on` dos dois.

A senha vai num arquivo `.env` na mesma pasta, **fora do git** (conferir com `git check-ignore .env`; se não estiver
ignorado, incluir no `.gitignore`), com `chmod 600`:

```
ZBX_DB_SENHA=<senha gerada no passo 4>
```

Não alterar mais nada no compose (portas, volumes da marca, nome do projeto). Depois:

```bash
docker compose -p <projeto> up -d zabbix-server zabbix-web
docker compose -p <projeto> stop postgres
```

## 9. Conferir que voltou

- `docker logs --tail 100 <zabbix-server>`: sem erro de banco (`cannot connect`, `database is down`, `schema`).
- O painel abre em `http://187.77.56.125:6710` com o mesmo login de antes; os painéis 403, 404 e 405 estão lá com os
  gráficos de antes de hoje.
- Depois de 5 minutos, o histórico cresce no DW:
  `psql "postgresql://zabbix:...@77.37.126.180:54320/DW_PLATAFORMA" -At -c "select to_timestamp(max(clock)) from history;"`
  mostra um horário de agora.

Se algo falhar aqui: **Voltar atrás**.

## 10. O banco antigo fica guardado

- O container `postgres` antigo fica **parado, não removido**, e o volume `zabbix-db` intacto por pelo menos 7 dias.
  Os dumps em `/PRODUCAO/backup-zabbix` também.
- A remoção será decidida depois pelo Erick; não remover agora.

---

## Voltar atrás (só se algo falhar entre os passos 6 e 9)

O banco antigo não foi alterado em nenhum momento; voltar é só apontar de novo para ele:

1. `cp docker-compose.yml.antes-migracao docker-compose.yml`.
2. `docker compose -p <projeto> start postgres` e `docker compose -p <projeto> up -d zabbix-server zabbix-web`.
3. Conferir o passo 9 contra o banco antigo.
4. Não apagar o schema `zabbix` do DW: deixar como está para olharmos o que falhou.

## Relatório

Ao terminar, mandar ao Erick, em poucas linhas: se a migração foi concluída, quanto tempo o Zabbix ficou parado, se a
conexão com o DW ficou com SSL e **só o que não deu certo e por quê**. Não mandar senhas.
