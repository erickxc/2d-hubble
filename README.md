# 2D HUBBLE

Monitoramento dos produtos da 2D Consultores no Zabbix da VPS 187. O repositório tem duas partes:

- **o painel 2D HUBBLE**, montado pela API do Zabbix com os scripts PowerShell;
- **os coletores**, que levam ao Zabbix os logs e as métricas de cada produto. São scripts Python que rodam no cron
  das VPS 187 e 77.

Este repositório é separado do Lens: aqui fica só o que é monitoramento. Até 02/12/2026 ele se chamava
`observabilidade-2d`. O GitHub redireciona o nome antigo, mas use o novo: `github.com/erickxc/2d-hubble`.

- Zabbix: `http://187.77.56.125:6710`. Dentro da VPS 187: `http://127.0.0.1:8080`.
- Painel: **Painéis → 2D HUBBLE** (id 402).

---

## Situação em 02/12/2026

| O quê | Situação |
|---|---|
| Painel 2D HUBBLE (4 abas: Agora, Produtos, Clientes, Servidores) | Aplicado no Zabbix |
| Alertas de erros nos logs (16 produtos) e de banco DW fora do alcance | Criados no Zabbix (pela API) |
| CPU e memória por produto (`produto.cpu`, `produto.memoria`) dos 8 produtos da 187 | Criados e calculando |
| Hosts `vps-77`, `pg-dw`, `pg-2d-hub`, `pg-zabbix` | Cadastrados **desativados**; os scripts da VPS gravam a senha do banco e ativam |
| Imagens do Docker (142 itens "não suportado"), Baixar XML e Virada, discos e rede do host `Zabbix server` | Feito pela API |
| Sondas com texto obrigatório (20 sites) | Feito pela API; 19 passam, o Metabase está fora do ar desde 01/12 |
| Coletor novo, bancos, compose e logo do login na VPS 187 | **Falta o admin rodar** `vps/instalar-187.sh` ([docs/ADMIN-VPS187.md](docs/ADMIN-VPS187.md)) |
| Agente, banco DW e coletores da VPS 77 | **Falta o admin rodar** `vps/instalar-77.sh` ([docs/ADMIN-VPS77.md](docs/ADMIN-VPS77.md)) |
| Alertas de coletor parado (Evolution, Harmonização em 15 min, os 8 da 77) e limpeza dos itens do Baixar XML | O Erick roda o script de configuração **depois** dos admins (ver "Depois dos admins") |

Enquanto os admins não rodam os scripts, algumas partes do painel ficam vazias:

- **Linhas de erro dos logs e uso (visitas, requisições):** dependem do coletor novo na 187.
- **CPU e memória dos produtos da 77:** dependem do agente na 77.
- **Logo do HUBBLE no login:** depende do passo 5 do `instalar-187.sh`.

## Arquivos

| Arquivo | O que faz | Onde roda |
|---|---|---|
| `painel-observabilidade.ps1` | Monta o painel **2D HUBBLE** pela API. Sem parâmetro só lê o Zabbix e grava `painel-observabilidade.json`; com `-Aplicar` grava o painel | Windows (PowerShell 5.1) ou `pwsh`, com o token do painel |
| `comum.ps1` | Partes comuns: endereço da API, lista de produtos (`$PRODUTOS`), paleta, réguas de cor, cartões, gráficos, tela de usabilidade | Carregado pelo painel |
| `zabbix-alertas-e-hosts.ps1` | **Configuração do Zabbix pela API**: tudo o que não precisa de comando na VPS. Faz o seguinte: itens e alertas (erros nos logs, banco DW, coletor parado); hosts `vps-77`, `pg-dw`, `pg-2d-hub` e `pg-zabbix`, desativados; discos e rede do host `Zabbix server`; limpeza das imagens do Docker; Baixar XML e Virada fora; sondas com texto obrigatório. Pode rodar de novo: só cria o que falta e corrige o que está diferente. As partes que dependem do coletor novo entram sozinhas quando ele já roda. Sem `-Aplicar` só lista | Windows, com o token **de admin** |
| `vps/instalar-187.sh`, `vps/instalar-77.sh` | **Instaladores de cada VPS**: o admin roda um por VPS. Primeiro com `--conferir`, que só confere e não altera nada; depois sem ele, para instalar. Explicação passo a passo em `docs/ADMIN-VPS187.md` e `docs/ADMIN-VPS77.md` | VPS 187 / VPS 77, como root |
| `vps/ajudante.py` | Partes dos instaladores em Python: senha dos bancos no Zabbix (texto secreto, pela entrada, nunca na linha de comando), ativar host, esperar o Ping e o agente, montar o arquivo extra do compose do Zabbix. Teste: `python3 vps/ajudante.py --teste` | VPS |
| `vps/teste.sh` | Teste dos dois instaladores de ponta a ponta, com docker, cron, agente e API do Zabbix simulados (o `docker compose config` é o real). Confere a conferência, a instalação, rodar duas vezes, a senha fora do registro e o cron. Não toca em VPS | Qualquer máquina com Docker (CLI) e Python |
| `coletor.py` | Os coletores, um por produto, sobre o mesmo motor: `python3 coletor.py <produto>`. `--teste` roda os testes com um Zabbix simulado | VPS 187 e VPS 77, no cron |
| `lens.py` | Métricas próprias do Lens (APDEX, telas, uso por cliente, dados), usadas por `coletor.py lens` | VPS 187 |
| `apura.py` | Métricas próprias do Apura (APDEX e telas por cliente, worker/ERP por grupo), usadas por `coletor.py apura` | VPS 187 |
| `uso.py` | Uso de qualquer produto a partir do log de acesso (nginx, uvicorn, gunicorn): visitas, requisições, erros 5xx, telas e, quando o log tem o tempo, tempo e APDEX. Hoje no Pregão e na Harmonização. Teste: `python -c "import uso; uso.teste()"` | VPS 187 |
| `marca/` | Marca da 2D no Zabbix: logo do login (2D HUBBLE), logos do menu, rodapé (`brand.conf.php`) e tema escuro (`tema-2d.css`, gerado por `gerar-tema.sh`). Montada no container web do Zabbix | VPS 187 |
| `previas/` | Prints da prévia visual do painel (dados simulados), usada para discutir o layout antes de aplicar no Zabbix. O HTML da prévia (`previa-hubble.html`) fica só na máquina do Erick (está no `.gitignore`) | Leitura |
| `painel-lens.ps1` | Painel antigo "2D Lens" (405). Substituído pela aba Clientes do HUBBLE; fica até o painel antigo ser apagado | — |
| `painel-apura.ps1`, `painel-capacidade.ps1` | Avisos: o conteúdo foi incorporado ao HUBBLE | — |
| `docs/ADMIN-VPS187.md` | Passo a passo do admin da 187 | Admin da 187 |
| `docs/ADMIN-VPS77.md` | Passo a passo do admin da 77 | Admin da 77 |
| `docs/SITUACAO-E-CASOS-DE-USO.md` | **Comece por aqui:** a ideia do projeto, a situação de cada serviço (03/12/2026), o que fazer em cada caso (site caiu, erros, memória, coletor parado…) e o que falta | Leitura |
| `docs/PENDENCIAS.md` | O que falta, quem faz e como conferir (detalhe de cada ponto, até 02/12) | Leitura |
| `docs/PEDIDO-PRICE-ACESSOS.md` | Pedido ao time da Price para ligar o registro de acessos (uso da Price no painel) e tirar os segredos do repositório | Time da Price |
| `docs/API-AVISOS.md` | Como montar um sistema de avisos (WhatsApp, e-mail, Teams) lendo os alertas pela API do Zabbix: rotas, campos, regras para não avisar duas vezes e exemplo em Python testado | Leitura |
| `docs/ESTUDO-PRODUTOS.md`, `docs/VALIDACAO-2026-11-25.md`, `docs/MIGRAR-BANCO-ZABBIX.md` | Estudos e registros anteriores | Leitura |
| `docs/INSTALAR-COLETORES-VPS187.md` | Instalação de 24/11, **substituída** pelo ADMIN-VPS187 | Histórico |

## Como as peças se ligam

```
VPS 187                                              VPS 77
  containers dos produtos                              containers dos produtos + banco DW (54320)
     │ docker logs                                        │ docker logs            ▲ porta 10050
     ▼                                                    ▼                        │ (a 187 pergunta)
  coletor.py <produto> (cron) ──API──┐      ┌──API (6710)── coletor.py <produto>   zabbix-agent2 (sistema)
  zabbix-agent2 (container) ◄─10050─ Zabbix server ─────────────────────────────────────┘
                                     │
                                     ▼
                              painel 2D HUBBLE  ◄── painel-observabilidade.ps1 (API, do Windows do Erick)
```

As três fontes de dados:

- **Coletores** (`coletor.py`). Leem o `docker logs` de cada produto e enviam pela API. Mandam:
  - as linhas de log;
  - a contagem e o texto das linhas de erro;
  - o sinal de vida de cada rodada;
  - as métricas próprias de cada produto (Lens, Apura, uso).
- **Agente do Zabbix.** Dá as métricas da máquina e de cada container: CPU, memória e situação, pelo template do
  Docker. Na 187 o agente roda em container e atende dois hosts:
  - `vps-187`, com o template 2D · VPS (Docker e o essencial da máquina);
  - `Zabbix server`, com o template Linux completo.

  Na 77 o agente é instalado no sistema e atende o host `vps-77`, com Linux e Docker, e o host `pg-dw`.
- **Sondas web** (template 2D · Site). Acessam o site de cada produto de fora e medem:
  - o código HTTP;
  - o tempo de resposta;
  - os dias que faltam para o certificado vencer;
  - depois do ADMIN-VPS187, um texto que só existe na página certa.

## O painel 2D HUBBLE

Um painel só, com quatro abas. Em todas, o seletor de período no alto vale para os gráficos e os totais.

| Aba | Pergunta que responde | O que mostra |
|---|---|---|
| **Agora** | O que está com problema agora? | Logo do HUBBLE, situação do banco DW da 77 (vermelho quando a 187 não alcança), problemas por gravidade, lista de problemas abertos de todos os sites e VPS, erros nos logs por produto (soma por hora) e as últimas linhas de erro de cada produto |
| **Produtos** | Como está este produto? | À esquerda a lista dos produtos; **clicar num produto** troca a direita para ele: logo do produto, situação do site, tempo agora, falhas e certificado, total de erros nos logs, uso no período (visitas, requisições, erros 5xx), gráficos de tempo de resposta, CPU, memória e requisições, gráfico de erros nos logs, últimas linhas de erro e os problemas do produto no período |
| **Clientes** | Como cada cliente usa o Lens e o Apura? | À esquerda os clientes (grupos "2D Lens · Clientes" e "2D Apura · Clientes"); clicar num cliente mostra visitas, requisições, APDEX, erros, tempos e o tempo por tela dele |
| **Servidores** | As máquinas aguentam? O monitoramento funciona? | VPS 187 e 77 (Docker, containers parados, CPU, carga, memória disponível, disco), memória e CPU por produto empilhadas, saúde do Zabbix (fila, caches, valores por segundo), pior leitura do banco DW e os problemas do Zabbix e das VPS |

### Os gráficos e cartões têm o detalhe do log?

Em parte. O log aparece em tabelas próprias, ao lado dos gráficos:

- **Aba Agora → "Últimos erros":** uma coluna por produto, com as últimas linhas de erro e o horário de cada uma.
- **Aba Produtos → "Últimos erros":** as linhas de erro do produto clicado, logo abaixo do gráfico de erros.

Clicar num ponto do gráfico ou num cartão **não** abre as linhas do log daquele momento: o Zabbix 7.0 não tem esse
recurso. O caminho para ver tudo é o próprio Zabbix:

- **Monitoramento → Dados recentes**, no host do produto: o item `app.log.erro` → **Histórico**. Ali ficam todas as
  linhas de erro, com filtro de período e de texto.
- **No `vps-187`:** os itens `app.log["<container>"]`. Eles guardam as linhas completas do Apura, do Pregão e da Harmonização, não só
  os erros.

As tabelas "Últimos erros" só aparecem depois que o coletor novo roda na 187 (ADMIN-VPS187, passos 1 a 3). Até lá, o
item `app.log.erro` não existe e o painel as deixa de fora.

### Limites conhecidos do painel

- **O clique troca o produto, não a chave.** Por isso o Lens tem cartões vazios na aba Produtos: as chaves dele são
  próprias (`lens.saude.*`). Os números do Lens estão na aba Clientes.
- **Gráficos de um item só.** O gráfico que segue o clique é o "gráfico clássico". O gráfico novo do Zabbix (svggraph)
  ficava preso no produto de referência.
- **"Sem permissão para o objeto referenciado".** Aparece num cartão quando o produto clicado não tem aquele item.
  Exemplos: certificado de um site sem HTTPS; CPU e memória dos produtos da 77 antes do agente.
- **Uso por cliente do Lens.** O Lens grava a rota como `/api/:empresa/...`, sem dizer qual é o cliente. Para mostrar
  o uso por cliente, o Lens precisa gravar o cliente no log. Está pendente de decisão.

## Coletores

| Produto | VPS | Containers | Cron | O que envia |
|---|---|---|---|---|
| `lens` | 187 | 2d-lens | `*/2` | Métricas do Lens (`lens.py`) e `dw.conexao` (a 187 alcança o banco DW: 1/0) |
| `apura` | 187 | apura-backend, apura-frontend, apura-worker | `*/5` | Logs (até 500 linhas por container e rodada, sem as checagens de saúde) e métricas por cliente e por grupo (`apura.py`) |
| `pregao` | 187 | pregao-backend, pregao-frontend, pregao-watcher | `*/5` | Logs (até 500) e uso (`uso.py`) |
| `harmonizacao` | 187 | harmonizacao-web | `*/5` | Logs (até 500) e uso (`uso.py`) |
| `hub` | 187 | 2d-hub-api-1, 2d-hub-postgres-1 | `*/30` | Só as linhas de erro |
| `alcance`, `opti-web` | 187 | alcance-app; opti-web | `*/30` | Só as linhas de erro |
| `evolution` | 187 | evolution-2d-evolution-1, evolution-2d-redis-1 | `*/30` | Só as linhas de erro (o banco do Evolution fica de fora) |
| `price` | 77 | os que têm `price` no nome | `*/5` | Só as linhas de erro |
| `metabase`, `minio`, `raptor`, `p578`, `darj`, `book-tevah`, `acessos` | 77 | achados por pedaço do nome | `*/30` | Só as linhas de erro |

Itens que **todo** produto grava:

- **No host do produto:**
  - `app.log.erros`: quantas linhas de erro houve na rodada;
  - `app.log.erro`: as próprias linhas, até 50 por rodada, as mais recentes;
  - `produto.cpu` e `produto.memoria`: a soma dos containers do produto. São itens calculados: o coletor só cria; quem
    calcula, a cada minuto, é o Zabbix.
- **No host da VPS** (`vps-187` ou `vps-77`):
  - `app.log.rodada["<produto>"]`: quantos valores a rodada enviou. Serve de sinal de vida.

O que conta como erro: linhas com `error`, `erro`, `exception`, `traceback`, `fatal`, `critical`, `panic`, `failed`
ou `falha`. Também contam:

- tempo esgotado: `timeout expired`, `max retries`;
- processo morto ou falta de memória: `sigkill`, `out of memory`;
- respostas HTTP 5xx no log de acesso.

As checagens de saúde do Apura não contam.

Na 77, o cron leva `ZABBIX_URL=http://187.77.56.125:6710/api_jsonrpc.php`. Sem ela, o coletor usa o padrão
`http://127.0.0.1:8080`, que só vale dentro da 187.

A configuração fica em `PRODUTOS`, no topo do `coletor.py`. Para incluir um produto novo:

1. **No `coletor.py`:** uma linha em `PRODUTOS`.
2. **No cron da VPS:** uma linha nova.
3. **No `zabbix-alertas-e-hosts.ps1`:** o produto em `$PRODUTOS` e em `$RODADA`, depois `-Aplicar`.
4. **No painel:** o nome em `$ATIVOS` (`painel-observabilidade.ps1`) e, se for um produto novo, uma linha em
   `$PRODUTOS` (`comum.ps1`), depois `-Aplicar`.

**O que o motor garante** (testado de ponta a ponta com Docker e um Zabbix simulado):

- **Nada perdido nem repetido entre rodadas.**
  - O ponto onde parou é gravado de forma segura (`estado-<produto>.json`).
  - O que o Zabbix recusa ou não recebe vai para uma fila e é reenviado na rodada seguinte, por até 1 hora.
  - Limites: cada rodada lê no máximo as 5000 linhas mais recentes de cada container. Se a rede cair logo depois de o
    Zabbix gravar um lote, esse lote pode aparecer duas vezes.
- **Containers independentes.** Um container com problema não para os outros.
- **Zabbix fora do ar.** A rodada não lê nada. A seguinte recupera até 6 horas para trás.
- **Uma rodada por vez.** Só roda uma rodada por produto de cada vez (`coletor-<produto>.lock`). Cada rodada gasta
  cerca de 27 MB de memória e 0,2 s de CPU.

**Saídas:** `0` tudo certo; `1` algum container ou envio falhou (detalhe na linha de erro, o resto segue); `2` Zabbix
indisponível ou token recusado.

**Arquivos na VPS**, em `/PRODUCAO/2d-lens-monitor`, a mesma pasta nas duas VPS:

- `zabbix-token.txt`: o token da API, só leitura do coletor;
- `estado-<produto>.json`: onde cada coletor parou;
- `pendentes-<produto>.json`: a fila de reenvio;
- `coletor-<produto>.lock`: a trava de uma rodada por vez;
- `coletor-<produto>.log`: a saída do cron.

**Volume:** cada linha de log vira um registro no banco do Zabbix, guardado por 7 dias. Se a saída disser "N acima do
teto", o produto escreve mais do que o teto por rodada. Nesse caso, aumente `max` ou passe o produto para `filtro`
(só erros) em `PRODUTOS`.

## Alertas (gatilhos)

| Alerta | Onde | Gravidade | Quando dispara |
|---|---|---|---|
| Banco DW (77) fora do alcance da VPS 187 | `vps-187` | Alta | As duas últimas medições (4 min) sem alcançar a porta 54320 da 77 |
| Muitos erros nos logs: `<produto>` | host de cada um dos 16 produtos | Média | 10 ou mais linhas de erro somadas em 30 min |
| Coletor de logs parado: `<produto>` | `vps-187` / `vps-77` | Média | Nenhuma rodada em 3 vezes a frequência do cron (`*/2` → 6 min, `*/5` → 15 min, `*/30` → 90 min) |
| Sonda do site, certificado, container parado, Docker, disco, CPU, memória | templates 2D · Site, 2D · VPS, Linux, Docker | conforme o template | Regras dos templates |

## Depois dos admins

Quando os admins mandarem o relatório, o Erick roda, no Windows, nesta pasta:

```powershell
powershell -File zabbix-alertas-e-hosts.ps1            # confere o que vai criar ou corrigir
powershell -File zabbix-alertas-e-hosts.ps1 -Aplicar   # alertas de coletor parado (Evolution e os 8 da 77), Harmonização em 15 min, itens do Baixar XML apagados
powershell -File painel-observabilidade.ps1 -Aplicar   # refaz o painel: entram as tabelas de erro, o uso, a VPS 77 e o disco dela
```

**Pode rodar a qualquer hora.** O script de configuração só mexe nos alertas de coletor parado e nos itens do Baixar
XML da 187 quando o coletor novo já roda lá; ele sabe porque o item `app.log.rodada["evolution"]` passa a existir.
Antes disso, o prazo de 15 minutos da Harmonização abriria alerta à toa, porque o cron antigo dela era de 30 em 30
minutos. Os da 77 nascem quando o coletor de cada produto já criou o item.

## Refazer o painel

```powershell
powershell -File painel-observabilidade.ps1            # só lê o Zabbix e gera painel-observabilidade.json
powershell -File painel-observabilidade.ps1 -Aplicar   # grava o painel 2D HUBBLE
```

**Tokens.** Ficam fora do repositório, em `%LOCALAPPDATA%\2d-lens-monitor\`:

- `zabbix-token-vps.txt`: o do painel;
- `zabbix-token-admin.txt`: o de admin, usado só no script de alertas. Vence em 01/01/2027.

Para usar outro arquivo, passe `-Token <arquivo>`. O endereço da API está no `comum.ps1`.

**Itens que ainda não existem.** O script do painel não quebra: o cartão sai e o gráfico fica vazio no host sem o item.
Depois que o item existir, é só refazer o painel.

**Painéis antigos.** "2D Apura" (404), "2D Lens" (405) e "Performance VPS 2D" (403) foram incorporados ao HUBBLE e
ficam até a revisão. Fazer cópia antes de apagar. "2D · Projetos" (401) é do admin e não entra.

## Segurança

- Tokens e senhas nunca entram no repositório. O `.gitignore` cobre os JSON gerados e as prévias.
- O usuário `zbx_monitor` dos bancos só tem o papel `pg_monitor`: lê estatísticas, não lê dados.
- **Atenção:** o site do Zabbix ainda é `http://` (sem HTTPS). O token dos coletores da 77 e as senhas de quem entra
  no site passam pela internet sem criptografia. Colocar HTTPS no Zabbix é o ponto 6 do `docs/PENDENCIAS.md`.
