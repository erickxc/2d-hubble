# Observabilidade 2D

Painéis do Zabbix da VPS 187 e os coletores que levam os logs e as métricas dos containers para eles.
Este repositório é separado do Lens: aqui fica só o que é monitoramento dos produtos.

| Arquivo | O que faz | Onde roda |
|---|---|---|
| `painel-observabilidade.ps1` | Monta o painel **2D HUBBLE** (id 402; até 01/12/2026 se chamava "Observabilidade 2D") pela API do Zabbix: uma aba por produto + aba Todos | Qualquer máquina com PowerShell e o token |
| `painel-capacidade.ps1` | Monta o painel **Performance VPS 2D** (id 404): capacidade da VPS 187 e saúde do Zabbix | Idem |
| `painel-apura.ps1` | Monta o painel **2D Apura** (id 405): tempo real do backend, memória no início do período × agora (vazamento), CPU do worker × tempo do backend, healthcheck, logs | Idem |
| `painel-lens.ps1` | Monta o painel **2D Lens** (id 401) no estilo novo: Experiência (APDEX, telas, cálculos, dados) e Uso, com filtro de Cliente. **Ainda não aplicado:** o 401 é do Admin e o usuário do token não pode editá-lo | Idem |
| `comum.ps1` | Partes comuns aos painéis: API, lista de produtos, paleta, réguas, cartões e gráficos | Carregado pelos painéis |
| `coletor.py` | **Coletores**, um por produto, sobre o mesmo motor: `python3 coletor.py <produto>` | **VPS 187** e **VPS 77**, no cron |
| `lens.py` | Regra das métricas do Lens (APDEX, telas, uso por cliente), usada por `coletor.py lens` | VPS 187 |
| `docs/ADMIN-VPS187.md` | **Passo a passo do admin da 187** (02/12/2026): cron, métricas da máquina, bancos, Docker, gatilhos, sondas | Admin da 187 |
| `docs/ADMIN-VPS77.md` | **Passo a passo do admin da 77** (02/12/2026): agente, firewall, banco DW, coletores, gatilhos | Admin da 77 |
| `docs/PENDENCIAS.md` | **Situação e pendências**: o que falta, quem faz e como conferir | Leitura |
| `docs/ESTUDO-PRODUTOS.md` | O que o Zabbix já tem de cada produto, riscos encontrados e o que falta | Leitura |

## Situação em 02/12/2026

- **2D HUBBLE** em 3 abas com navegador de produtos, já aplicado no Zabbix. Os erros, a CPU e a memória de cada produto
  vêm dos itens que o coletor grava no host do produto (`app.log.erros`, `app.log.erro`, `produto.cpu`,
  `produto.memoria`).
- **Baixar XML e Virada saem do monitoramento**: sem coletor, gatilho, sonda nem itens de container (o host
  `2d-baixar-xml` é desativado).
- **Evolution** entra só com logs (`coletor.py evolution`, a cada 30 min). O banco dele não é monitorado.
- **Harmonização** passa a `*/5` (mede uso, como o Pregão).
- **VPS 77** ganha agente do Zabbix, o banco DW monitorado e coletor dos 8 produtos dela.
- **Bancos PostgreSQL** do 2D Hub, do Zabbix e o DW passam a ter host próprio (`pg-2d-hub`, `pg-zabbix`, `pg-dw`).
- O que o admin de cada VPS executa: [docs/ADMIN-VPS187.md](docs/ADMIN-VPS187.md) e
  [docs/ADMIN-VPS77.md](docs/ADMIN-VPS77.md). Até eles rodarem, o cron da 187 continua o de 30/11.
- **Depois do ADMIN-VPS187** o template "2D · VPS" perde os itens próprios de CPU, carga e memória (as mesmas chaves
  vêm do template Linux); os painéis Performance VPS 2D e 2D · Projetos têm de ser regenerados.

## Situação em 30/11/2026

- **01/12/2026:** o painel "Observabilidade 2D" (402) passou a se chamar **2D HUBBLE** (só o nome; as abas ficaram
  iguais). O `painel-observabilidade.ps1` acha o painel pelo nome novo ou pelo antigo.

- **Números dos painéis mudaram** no Zabbix. Valem estes: Observabilidade 2D **402**, Performance VPS 2D **403**,
  2D Apura **404**, 2D Lens **405** (já no estilo novo, abas Experiência e Uso). O 401 agora é "2D · Projetos".
  Os scripts acham o painel pelo nome, então não dependem do número. Os números citados abaixo e em `docs/` são os
  de 24/11.
- **Coletores instalados** na VPS 187 pelo admin: os 8 `app.log.rodada[...]` recebem a cada rodada e só um coletor do
  Lens roda (sem duplicação). Painéis Observabilidade 2D e 2D Apura reaplicados com as colunas de log.
- Não conferido: os gatilhos "Coletor … parado" (o login usado não abre a configuração dos hosts).
- **Apura · tela padrão de usabilidade** (`TelaUsabilidade` no `comum.ps1`, aba **Usabilidade**): visitas, requisições,
  APDEX, erros, lentas, tempos e o detalhe por tela, com filtro "Todos os clientes" ou um cliente. As contagens vêm do
  log do site (nginx do `apura-frontend`, que tem toda chamada); o backend só registra o tempo das requisições de
  200 ms ou mais, então o tempo médio é "das lentas" e as demais entram no APDEX como satisfeitas.
- **Apura por cliente** (`apura.py`): o log das telas traz só o número do cliente (`cliente_id=9`); o host nasce
  "Apura · Cliente 9" e ganha o nome quando ele entra em `NOMES`, no topo do `apura.py` (só o nome visível muda, o
  histórico fica). O processamento e o ERP já vêm pelo nome do grupo. As abas **Clientes** e **Processamento** do painel
  2D Apura entram no `painel-apura.ps1 -Aplicar` depois que o coletor criar os hosts na VPS.

## O que mudou em 24/11/2026

**No Zabbix (só painéis, nada de host, item ou gatilho):**
- Painel **Observabilidade 2D** (403, nasceu como "2D · Pregão"): abas **Todos**, 2D Hub, Alcance, Apura, Baixar XML,
  Harmonização, Lens, Opti Web e Pregão. Cada aba: logo (ou nome), situação do site (OK verde ou vermelho), tempo agora
  e pico, falhas da sonda no período, certificado; uma linha por container (CPU e memória, média e pico, falta de
  memória); gráficos de tempo, memória e CPU; tabela **Logs** e ocorrências. Tudo segue o filtro de período.
- Painéis **Performance VPS 2D** (404) e **2D Apura** (405), novos.

**No KB:** logos com margem igual para o Zabbix, publicadas em `https://kb-2d.vercel.app/marca/zabbix/`
(o painel carrega de lá; os arquivos ficam no repositório do Lens, em `kb/public/marca/zabbix/`).

**Coletores:** um por produto (`coletor.py`), todos sobre o mesmo motor. O do Lens substitui o
`coletor-logs-docker.py` do repositório do Lens, com a mesma regra de métricas e sem os problemas dele: perdia
métricas se ficasse parado mais de 10 min, podia travar de vez com o arquivo de estado corrompido, duplicava valores
quando o envio falhava no meio e relia o log inteiro do container a cada rodada.

## Coletores (VPS 187 e VPS 77)

| Produto | VPS | Containers | Cron | O que envia |
|---|---|---|---|---|
| `lens` | 187 | 2d-lens | `*/2` | Métricas (APDEX, rotas, telas, uso por cliente, dados, deploy) e `lens.logs.bruto`, como o coletor antigo; `dw.conexao` (a 187 alcança o DW) |
| `apura` | 187 | apura-backend, apura-frontend, apura-worker | `*/5` | Logs (até 500 por container e rodada, sem as checagens de saúde) e métricas (`apura.py`): APDEX e tempo de cada tela **por cliente** (host `apura-cliente-<nº>`, grupo "2D Apura · Clientes") e worker/ERP **por grupo** (host `apura-grupo-<grupo>`, grupo "2D Apura · Grupos") |
| `pregao` | 187 | pregao-backend, pregao-frontend, pregao-watcher | `*/5` | Logs (até 500) e uso (`uso.*`) |
| `harmonizacao` | 187 | os containers dele | `*/5` | Só as linhas de erro e uso (`uso.*`) |
| `hub`, `alcance`, `opti-web` | 187 | os containers de cada um | `*/30` | Só as linhas de erro (error, exception, traceback, fatal…) |
| `evolution` | 187 | evolution-2d-evolution-1, evolution-2d-redis-1 | `*/30` | Só as linhas de erro (o banco do Evolution fica de fora) |
| `price` | 77 | os que têm `price` no nome | `*/5` | Só as linhas de erro |
| `metabase`, `minio`, `raptor`, `p578`, `darj`, `book-tevah`, `acessos` | 77 | achados pelo nome | `*/30` | Só as linhas de erro |

Todo produto grava também, no host dele, `app.log.erros`, `app.log.erro`, `produto.cpu` e `produto.memoria`. Na 77 o
cron leva `ZABBIX_URL=http://187.77.56.125:6710/api_jsonrpc.php` e os itens de rodada ficam no host `vps-77`.

A configuração fica em `PRODUTOS`, no topo do `coletor.py`. Produto novo = uma linha ali + uma linha no cron.

**O motor garante** (testado de ponta a ponta com Docker e um Zabbix simulado):
- nada perdido nem repetido entre rodadas: estado gravado de forma atômica; o que o Zabbix recusa (item recém-criado
  leva alguns segundos para aceitar valores) ou o que não chega (rede) vai para a fila de pendentes e é reenviado uma
  só vez na rodada seguinte, por até 1 h (contada pelo horário da linha). Limites: cada rodada lê no máximo as 5000
  linhas mais recentes de cada container (acima disso as mais antigas ficam de fora), e se a rede cair depois de o
  Zabbix gravar um lote, esse lote volta na rodada seguinte e pode aparecer duas vezes;
- stdout e stderr em ordem de tempo; duas linhas no mesmo nanossegundo não se sobrescrevem no Zabbix;
- um container com problema não para os outros; com o Zabbix fora do ar a rodada não lê nada, e a seguinte recupera
  até 6 h para trás;
- só uma rodada por produto de cada vez; memória limitada (cerca de 27 MB e 0,2 s de CPU por rodada no teste).

**Saídas:** código 0 tudo certo; 1 algum container ou envio falhou (detalhe na linha de erro, o resto segue);
2 Zabbix indisponível.

**Sinal de vida:** cada produto grava, a cada rodada, quantos valores enviou em `app.log.rodada["<produto>"]` (host
`vps-187` ou `vps-77`). Gatilho por produto, gravidade Média, com 3× a frequência: `nodata(/vps-187/app.log.rodada["lens"],6m)=1`;
os de 5 min com 15m; os de 30 min com 90m. O Lens mantém também o gatilho dele ("Coletor de logs do Lens parado"),
que continua funcionando.

**Arquivos** em `/PRODUCAO/2d-lens-monitor` (variável `ESTADO`): `zabbix-token.txt` (lido), `estado-<produto>.json`,
`pendentes-<produto>.json`, `coletor-<produto>.lock`. Endereço da API: variável `ZABBIX_URL` (padrão
`http://127.0.0.1:8080/api_jsonrpc.php`, o mesmo do coletor antigo do Lens).

**Volume:** cada linha de log vira um registro no banco do Zabbix por 7 dias. Se a saída disser "N acima do teto", o
produto escreve mais do que o teto por rodada: aumentar `max` ou passar para `filtro` (só erros) em `PRODUTOS`.

## Instalar

O passo a passo completo, com cron, gatilhos e conferência, está em [docs/ADMIN-VPS187.md](docs/ADMIN-VPS187.md)
(VPS 187) e [docs/ADMIN-VPS77.md](docs/ADMIN-VPS77.md) (VPS 77). Em resumo: `git pull` (ou `git clone` na primeira
vez) em `/PRODUCAO/observabilidade-2d`, `python3 coletor.py --teste` (deve imprimir `ok`), token em
`/PRODUCAO/2d-lens-monitor/zabbix-token.txt`, cada produto rodado duas vezes na mão (na primeira é normal "Item is not
in configuration cache") e uma linha por produto no cron. Depois, avisar o Erick para reaplicar os painéis.

## Painel Performance VPS 2D (id 404)

| Aba | Pergunta | O que mostra |
|---|---|---|
| **Capacidade** | A VPS 187 aguenta? Cabe mais um produto? | CPU, carga, memória disponível (agora e mínimo no período), disco, containers parados; memória e CPU por produto empilhadas (o topo é o total da VPS); fatia de memória de cada produto |
| **Zabbix** | O monitoramento está funcionando? | Itens atrasados, fila, valores por segundo, caches, processos ocupados, problemas do próprio Zabbix |

Como cada produto foi no mês fica no Observabilidade 2D (aba Todos, com o filtro em "Este mês").

## Refazer os painéis

```powershell
powershell -File painel-observabilidade.ps1            # só lê o Zabbix e gera painel-observabilidade.json
powershell -File painel-observabilidade.ps1 -Aplicar   # grava o painel 403
```

O token fica em `%LOCALAPPDATA%\2d-lens-monitor\zabbix-token-vps.txt` (ou `-Token <arquivo>`). O endereço da API
está no `comum.ps1` (`http://187.77.56.125:6710`). Na VPS, com `pwsh`, use `-Token` e troque o endereço para o local.

Para pôr outro produto no painel, inclua o nome em `$ATIVOS` (a tabela `$PRODUTOS` já tem os 21 produtos com sonda).

## Pendências

Tudo o que falta (gatilhos, HTTPS, permissão no 2D Lens, porta da API do Apura, sondas, VPS 77), com quem faz e como
conferir: `docs/PENDENCIAS.md`.
