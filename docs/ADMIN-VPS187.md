# VPS 187: instalar o 2D HUBBLE (coletores, bancos, compose do Zabbix e logo do login)

Guia do admin da VPS 187. Versão de 02/12/2026. Substitui o passo a passo manual anterior e o
[INSTALAR-COLETORES-VPS187.md](INSTALAR-COLETORES-VPS187.md).

**Resumo para o admin:** tudo o que dava para fazer pelo site e pela API do Zabbix já foi feito pelo Erick. Na VPS, o
trabalho é rodar **um script**, em duas etapas:

1. **Conferência** (`--conferir`): só olha a máquina e não altera nada.
2. **Instalação**: só depois da conferência sem problemas.

No fim, mande ao Erick o bloco "RELATÓRIO" que o script imprime.

> **Atualização de 04/12/2026: Harmonização da 187 vira coletor só de erros.** Se a 187 já foi instalada, basta rodar
> o script de novo, nas mesmas duas etapas (`--conferir` e depois a instalação). No cron, a linha
> `coletor.py harmonizacao` (a cada 5 min) vira `coletor.py harmonizacao-187` (a cada 30 min): o container
> `harmonizacao-web` desta máquina é uma cópia, e o site público aponta para a VPS 77. O uso da Harmonização passa a ser
> medido lá. Continuam 8 coletores. Fazer **no mesmo dia** que a 77 (ver [ADMIN-VPS77.md](ADMIN-VPS77.md)). O alerta
> "Coletor de logs parado: harmonizacao" da 187 é desligado pelo Erick, pela API, depois disso.

---

## 1. Antes de rodar: validar o script

O script mexe em produção: cron, banco de dados e containers do Zabbix. Por isso, antes de instalar, **peça a validação**
ao seu Claude Code (ou faça você mesmo):

1. **Ler os arquivos.** São estes:
   - `vps/instalar-187.sh`: o script;
   - `vps/ajudante.py`: as partes em Python, como a API do Zabbix e o arquivo do compose;
   - este documento.
2. **Conferir o que o script faz.** Ele faz só o que está na seção 3 abaixo. Não pode tocar em container de produto, no
   servidor nem no banco do Zabbix, nem no banco do Evolution. Nenhuma senha pode aparecer na tela nem no registro.
3. **Rodar a conferência**, que não altera nada:

   ```sh
   cd /PRODUCAO/observabilidade-2d 2>/dev/null || cd /PRODUCAO/2d-hubble
   git pull --ff-only
   bash vps/instalar-187.sh --conferir
   ```

   A última parte da saída é a "CONFERÊNCIA":
   - **"187 pronta: pode rodar a instalação":** siga para a seção 2.
   - **Lista "Resolver antes de instalar":** **não instale**. Mande a lista ao Erick.
4. **Se a leitura achar algo errado ou arriscado, não rode.** Mande o trecho e o motivo ao Erick.

O repositório também tem um teste dos dois scripts com tudo simulado (`bash vps/teste.sh`). Ele roda em qualquer máquina
com Docker e Python e não toca na VPS. O Erick já rodou: 21 de 21 conferências ok.

## 2. Instalar

```sh
cd /PRODUCAO/observabilidade-2d 2>/dev/null || cd /PRODUCAO/2d-hubble
bash vps/instalar-187.sh
```

Leva de 3 a 6 minutos. A maior parte é espera:

- 1 minuto entre as duas voltas dos coletores;
- até 4 minutos esperando o Zabbix ler cada banco pela primeira vez.

Rode como root. O script grava tudo o que mostra na tela também em
`/PRODUCAO/2d-lens-monitor/instalar-187-<data>.log`.

No fim aparece:

```
================ RELATÓRIO (mande ao Erick) ================
187 ok
```

ou a lista do que não deu certo, uma linha por problema. Mande esse bloco ao Erick, do jeito que saiu.

Pode rodar de novo quantas vezes precisar. O que já está certo fica como está. A senha do usuário de monitoramento dos
bancos é trocada e regravada no Zabbix: isso é esperado.

## 3. O que o script faz, passo a passo

### Passo 1. Repositório

- **Move a pasta.** O repositório mudou de nome em 02/12/2026 (`observabilidade-2d` virou `2d-hubble`). O script move
  `/PRODUCAO/observabilidade-2d` para `/PRODUCAO/2d-hubble`.
- **Atualiza o código.** Troca o endereço do GitHub e dá `git pull --ff-only`. Esse comando recusa atualizar se houver
  mudança local, e aí o script para.
- **Nada se perde.** O estado dos coletores fica em `/PRODUCAO/2d-lens-monitor`, que não muda: nada se perde nem se
  repete.
- **Testa.** Roda os testes do coletor e do ajudante, com Zabbix simulado: não enviam nada.
- **Confere a API.** Confere que a API do Zabbix (`127.0.0.1:8080`) aceita o token de
  `/PRODUCAO/2d-lens-monitor/zabbix-token.txt`.
- **Quando para.** Se as duas pastas existirem, se o `git pull` recusar ou se um teste falhar, o script **para** antes
  de mexer em qualquer outra coisa.

### Passo 2. Cron

Guarda uma cópia do cron atual em `/PRODUCAO/2d-lens-monitor/crontab-antes-<data>.txt`. Depois troca o bloco inteiro dos
coletores por este:

| Coletor | Frequência | O que mudou |
|---|---|---|
| lens | a cada 2 min | — |
| apura, pregao | a cada 5 min | — |
| harmonizacao-187 | a cada 30 min | desde 04/12: só erros da cópia da 187 (o uso é medido na 77) |
| hub, alcance, opti-web | a cada 30 min | — |
| evolution | a cada 30 min | **novo**; só os logs (o banco do Evolution não é monitorado) |
| baixar-xml | — | **sai**: Baixar XML e Virada estão fora do monitoramento |

As outras linhas do cron (backups, rotinas dos produtos) ficam iguais. Se o coletor antigo do Lens
(`coletor-logs-docker.py`) ainda estiver no cron, sai também: o coletor novo faz o mesmo trabalho, e os dois juntos
mandariam as métricas do Lens em dobro.

Se os coletores estiverem no cron de **outro usuário** ou em `/etc/cron.d`, o script não mexe no cron e avisa no
relatório.

### Passo 3. Coletores, duas voltas

Roda cada um dos 8 coletores, espera 1 minuto e roda de novo.

- **Por que duas voltas.** A primeira cria os itens novos no Zabbix. O Zabbix leva alguns segundos para aceitar valor
  num item novo; o que ficou recusado vai numa fila e entra na segunda volta.
- **O que vai para o relatório.** Só a segunda volta conta: um coletor com código diferente de 0 vira uma linha no
  relatório.

Itens que passam a chegar:

- **Nos 8 hosts dos produtos:** `app.log.erros`, `app.log.erro`, `produto.cpu` e `produto.memoria`.
- **No `vps-187`:** a rodada do Evolution e `dw.conexao`, que diz se a 187 alcança o banco DW da 77.
- **No Pregão:** os itens de uso (os da Harmonização vêm da 77 desde 04/12).

### Passo 4. Usuário de monitoramento nos bancos do 2D Hub e do Zabbix

Em `2d-hub-postgres-1` e `zabbix-2d-postgres-1`, o script cria o usuário `zbx_monitor` com uma senha gerada na hora
(`openssl rand`).

- **O que o usuário pode fazer.** Recebe só o papel `pg_monitor` do PostgreSQL: lê estatísticas (`pg_stat_*`), não lê
  as tabelas de dados e não altera nada.
- **Onde a senha fica.** Só na memória do script, até ir para o Zabbix no passo 6. Não aparece na tela nem no registro
  (o teste confere isso).
- **O banco do Evolution** fica de fora.
- **Sem o plugin de PostgreSQL no agente**, o passo é pulado. Os dois bancos ficam sem monitoramento e o resto segue.

### Passo 5. Compose do Zabbix: arquivo extra e recriação do agente e do web

Três ajustes no Zabbix, sem editar o `docker-compose.yml` original (que fica dentro do repositório do Lens):

| Ajuste | Serviço | Para quê |
|---|---|---|
| Processos da máquina (`pid: host`) | agente | O template Linux passa a contar os processos da VPS; hoje vê só o dele |
| Rede do banco do 2D Hub | agente | O agente alcança o `2d-hub-postgres-1`; as redes que ele já tem continuam |
| Marca do 2d-hubble | web | Tela de login com a **logo do 2D HUBBLE**; logos, rodapé e tema passam a vir de `/PRODUCAO/2d-hubble/marca` |

Como funciona:

- **Projeto e arquivo certos.** O script lê do próprio container o nome do projeto (`zabbix-2d`), a pasta e o arquivo do
  compose. Isso evita o risco de um `docker compose` sem `-p` criar um segundo Zabbix vazio.
- **Arquivo extra.** Os ajustes vão num arquivo à parte, ao lado do original: `docker-compose.override.yml`. O Docker
  Compose junta os dois, inclusive num `docker compose up` simples nessa pasta. O arquivo começa com um comentário
  dizendo quem o gerou.
- **Validação antes.** O resultado é conferido com `docker compose config` antes de aplicar.
- **O que é recriado.** Só o agente e o web, com `--no-deps`. O servidor e o banco do Zabbix não reiniciam, e o script
  confere isso pelo horário de início deles.
- **Se a recriação falhar.** O arquivo extra é renomeado para `.falhou-<data>` e o agente e o web voltam com o compose
  original.
- **Arquivo extra que não é do script.** Se já existir um com outro conteúdo, o passo é pulado e nada é alterado.
- **Conferências no fim.** O agente com `pid` do host e na rede do banco, e a tela de login (`127.0.0.1:8080`) com a
  marca do HUBBLE.

Efeito esperado: o host `Zabbix server` pode abrir o aviso "System name has changed", porque o agente recriado ganha
outro nome interno. Pode fechar.

### Passo 6. Senha no Zabbix, hosts ativados e Ping

- **Senha.** Grava a senha de cada banco na macro `{$PG.PASSWORD}` do host `pg-2d-hub` ou `pg-zabbix`, como **texto
  secreto**. A senha vai pela entrada do Python, não pela linha de comando, onde apareceria no `ps`.
- **Hosts.** Ativa os dois hosts. Eles foram criados desativados pelo Erick, já com o template e as macros de conexão.
- **Ping.** Espera até 4 minutos o item Ping (`pgsql.ping`) de cada banco dar 1. Se não der, o motivo dado pelo Zabbix
  vai para o relatório.

## 4. Já feito pelo Erick pela API (02/12/2026): não refazer

O script `zabbix-alertas-e-hosts.ps1` já fez tudo isto pela API:

- **Alertas criados:**
  - "Banco DW (77) fora do alcance da VPS 187" (Alta);
  - "Muitos erros nos logs" nos 16 produtos (Média).
- **CPU e memória por produto** (`produto.cpu`, `produto.memoria`) nos 8 produtos da 187.
- **Hosts criados desativados:**
  - `vps-77` (templates Linux e Docker, agente passivo) e `pg-dw`;
  - `pg-2d-hub` e `pg-zabbix` (template PostgreSQL by Zabbix agent 2).
- **Host `Zabbix server`.** Já tem o template Linux, pelo mesmo agente do `vps-187`. Agora os discos são lidos só em
  `/hostfs`; os falsos (`/etc/hosts`, `/etc/hostname`, `/etc/resolv.conf`) somem em até 7 dias. A descoberta de rede
  foi desligada: ela lia a placa do container.
- **Docker.** Os 142 itens de imagem foram apagados e a descoberta de imagens foi desligada. Baixar XML e Virada saíram
  da descoberta de containers, e os 5 alertas "Container parado" deles foram apagados. O host `2d-baixar-xml` foi
  desativado.
- **Sondas.** 20 sites passaram a exigir um texto que só existe na página certa. Todos foram conferidos na página real
  e passam. O Metabase ficou sem texto, porque está fora do ar desde 01/12.

**O Erick faz depois do seu relatório** (o script dele detecta sozinho que o coletor novo já roda):

- cria os alertas "Coletor de logs parado" do Evolution e dos 8 produtos da 77;
- muda o da Harmonização para 15 minutos;
- apaga os itens de log do coletor do Baixar XML;
- refaz o painel 2D HUBBLE.

## 5. Se precisar desfazer

| O quê | Como |
|---|---|
| Cron | `crontab /PRODUCAO/2d-lens-monitor/crontab-antes-<data>.txt` (cópia feita pelo passo 2) |
| Compose do Zabbix | Apagar o `docker-compose.override.yml` da pasta do compose do Zabbix (a pasta aparece no registro) e recriar só o agente e o web com o compose original: `docker compose -p zabbix-2d -f <arquivo original> up -d --no-deps zabbix-agent zabbix-web` |
| Usuário dos bancos | `DROP ROLE zbx_monitor;` em cada banco. Antes, desativar `pg-2d-hub` e `pg-zabbix` no Zabbix, senão eles alertam |
| Pasta | Não precisa voltar: o cron antigo é que apontava para a pasta antiga |

## 6. Não tocar

- **Containers de produto**: não parar, não reiniciar, não recriar. O script não mexe neles.
- **Baixar XML e Virada continuam funcionando normalmente.** Sai só o **monitoramento** deles: o coletor de logs, os
  alertas, a sonda e os itens no Zabbix. Os containers, as rotinas e as linhas de cron do próprio produto, como as
  automações do Baixar XML, não são tocados nem conferidos.
- **Repositório do Lens** (`/PRODUCAO/2d-lens`): não dar `git checkout`, `git stash`, `git reset` nem `git clean` por
  causa do arquivo extra do compose. Ele não faz parte do repositório do Lens.
- **`/PRODUCAO/2d-lens-monitor`**: não apagar `zabbix-token.txt`, `ultimo.txt`, `estado-*.json` nem `pendentes-*.json`.
  Eles guardam onde cada coletor parou.
- **Senhas e token**: nunca no relatório.
