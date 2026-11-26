# Validação de 25/11/2026: coletores, pendências e cálculos

O que foi conferido no código deste repositório, o que foi corrigido e o que não deu para conferir daqui.
Nada foi rodado contra o Zabbix, a VPS ou o DW. Os painéis passaram só por leitura do código.

## Como repetir

```sh
python3 coletor.py --teste    # deve imprimir: ok
```

O teste não usa Docker nem Zabbix. Em 25/11 imprimiu `ok` com Python 3.12. As duas linhas de aviso que aparecem antes
(`e.json ilegível` e `token do Zabbix não foi lido`) são esperadas: vêm de casos que o próprio teste provoca.

## Bugs corrigidos

| # | Onde | Antes | Depois | Assert novo no `--teste` |
|---|---|---|---|---|
| A | `lens.py`, `estado_inicial` | Na troca do coletor antigo, o novo reenviava as linhas do mesmo milissegundo da última linha que o antigo já tinha enviado (o antigo comparava em ms, o novo compara em ns) | O carimbo de partida vai até o fim daquele milissegundo (`...123999999Z`): nada é reenviado | `ultimo.txt` = `1795521600123` dá `2026-11-24T12:00:00.123999999Z`; uma linha em `.123456789` não volta e uma em `.124000000` volta |
| C | `coletor.py`, `rodar` | Sem o arquivo `zabbix-token.txt`, a rodada morria com erro solto do Python e saía com código 1 | Mensagem clara e código 2 (Zabbix indisponível), como o README promete | Pasta sem token: `rodar('hub')` devolve 2 |

Os dois asserts foram rodados contra o código de antes da correção e falharam:
- A: `AssertionError: 2026-11-24T12:00:00.123000000Z`.
- C: no Windows a falha aparece como `PermissionError` ao apagar a pasta temporária, porque o erro de arquivo não
  encontrado escapa de `rodar` com a trava ainda aberta. No Linux aparece como `FileNotFoundError`.

Depois das correções, o teste inteiro passa.

Fora isso, só mudou texto: a garantia no início do `coletor.py` e na função `enviar` agora diz exatamente o que o motor
garante, com os limites da seção abaixo.

## Riscos conhecidos (documentados, não corrigidos)

Ficaram de fora porque corrigir pediria mudar o desenho, não só consertar uma linha.

- **Até 5000 linhas por container e rodada** (`--tail`). Se um container escrever mais que isso entre duas rodadas,
  as mais antigas não são lidas. Estava escrito "nada perdido"; o README agora traz esse limite.
- **Reenvio depois de queda de rede.** Se a conexão cair depois de o Zabbix gravar um lote e antes da resposta
  chegar, o lote volta na rodada seguinte e pode aparecer duas vezes. Também foi para o README.
- **Pendentes vencem pelo horário da linha**, não pelo horário do envio: uma linha de 50 min atrás tem só 10 min
  para ser reenviada.
- **Falha da regra extra com logs ligados (latente).** Se a regra do produto falhar num produto que também envia logs,
  os logs saem e o estado não avança, então seriam reenviados. Hoje nenhum produto junta as duas coisas (o Lens envia
  só pela regra dele), então não acontece.
- **Linha "envenenada" no Lens.** Uma linha `[metrica]` com JSON válido mas campo estranho (por exemplo, `"e": null`,
  data `d` inválida ou lote que não é objeto) derruba a regra a cada rodada até sair da janela de 6 h. Nesse tempo as
  métricas do Lens não andam. No coletor antigo a janela era de 10 min.
- **Fuso em `lens.dados.fim`**: usa o fuso da máquina, igual ao antigo.
- **Requisição sem `ms`** ganha nota 1 no APDEX, igual ao antigo.
- **Desempate entre rodadas**: duas rodadas que mandem valores ao mesmo item no mesmo milissegundo podem colidir no
  ns. É improvável e não foi tratado.
- **Descrição do host** criada por `garantir_itens` ainda cita `coletor-logs-docker.py`. É só texto.

## Diferenças em relação ao coletor antigo do Lens

O antigo foi lido no repositório do Lens (`monitoramento/coletor-logs-docker.py`, no ramo `main`, só leitura). O
caminho indicado na tarefa não existe na cópia local; por isso a leitura foi feita pelo histórico do git.

A regra das métricas (APDEX, tempos, telas, uso, dados, deploy) é a mesma. Mudou a forma de ler e enviar:

| Ponto | Antigo | Novo |
|---|---|---|
| Leitura | `--since 10m`, sem limite de linhas | Desde a última linha lida (até 6 h), no máximo 5000 linhas |
| Estado | `ultimo.txt` em ms | `estado-lens.json` em ns, gravado de forma atômica |
| Envio que falha no meio | Reenviava tudo | Só o que não entrou, em lotes de 200, por até 1 h |
| Horário "agora" | Pego depois da leitura | Pego no início da rodada |
| Mensagens | Com cores e espaços | Sem cores e sem espaços nas pontas |
| Saída | `coletor.log` próprio | stdout e stderr (o cron grava em `coletor-lens.log`) |
| Trava | Nome próprio | `coletor-lens.lock` |
| Sem token | Código 1 | Código 2 |
| Linha "envenenada" | Sai da janela em 10 min | Sai em 6 h (ver riscos) |

## Cálculos conferidos com asserts

| Cálculo | Casos |
|---|---|
| APDEX, Visão geral (T = 1 s) | 1000 ms = 1; 4000 ms = 0,5; 4001 ms = 0; status 500 = 0; `/api/health` fica sem nota |
| APDEX, Busca (T = 0,3 s) | 300 ms = 1; 301 ms = 0,5; 1200 ms = 0,5; 1201 ms = 0 |
| Atraso em dias úteis (segunda a sábado) | Segunda com dados até sábado = 0; até sexta = 1. Domingo com dados até sábado = 0; até sexta = 1. Terça com dados até sábado = 1 (domingo não conta). Quarta com dados até segunda = 1 |
| ms para s | 812 ms = 0,812 s (rota); 1080 ms = 1,08 s (etapa); 1430 ms = 1,43 s (tela) |
| ns para ms | `.123999999` = 123 ms (trunca); sem fração = 0; `.5` = 500 ms |
| Desempate de horário | Mesmo ns no stdout e no stderr: a segunda anda 1 ns. No último ns do segundo (`.999999999`), passa para o segundo seguinte com ns 0 |

## Pendências (`docs/PENDENCIAS.md`)

Conferidas contra o código:

- **Não batia:** dizia que `painel-*.ps1 -Aplicar` criava os gatilhos de container parado do Pregão. Nenhum painel
  cria gatilho (não há `trigger.create` em nenhum `.ps1`). O texto foi corrigido.
- **Batem:** as 8 linhas do cron; a chave do container com `/<container>`, igual à usada em `painel-observabilidade.ps1`;
  os prazos do sinal de vida (6m, 15m, 45m e 90m, três vezes a frequência); a variável `$zabbix` no `comum.ps1`.

## Painéis (só leitura do código)

- `comum.ps1` só grava com `-Aplicar`, e a lista de produtos dele bate com a do `coletor.py`.
- Todos os `painel-*.ps1` param antes de qualquer `dashboard.update` ou `dashboard.create` quando falta `-Aplicar`.
- Nenhum problema encontrado.

## O que não deu para conferir daqui

- Nada na VPS 187: cron, `docker logs`, arquivos em `/PRODUCAO/2d-lens-monitor`.
- Nada na API do Zabbix: itens, gatilhos, painéis aplicados (o token atual é recusado e não era para gravar nada).
- Os números do README "cerca de 27 MB e 0,2 s de CPU por rodada" e "testado de ponta a ponta com Docker e um Zabbix
  simulado": não há registro desse teste no repositório.
- O caminho do coletor antigo indicado na tarefa não existe na cópia local do Lens (lido pelo histórico do git).
