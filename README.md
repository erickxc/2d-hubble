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
| `coletor.py` | **Coletores**, um por produto, sobre o mesmo motor: `python3 coletor.py <produto>` | **VPS 187**, no cron |
| `lens.py` | Regra das métricas do Lens (APDEX, telas, uso por cliente), usada por `coletor.py lens` | Idem |
| `docs/PENDENCIAS.md` | **Situação e pendências**: o que falta, quem faz e como conferir | Leitura |
| `docs/ESTUDO-PRODUTOS.md` | O que o Zabbix já tem de cada produto, riscos encontrados e o que falta | Leitura |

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

## Coletores (VPS 187)

| Produto | Containers | Cron | O que envia |
|---|---|---|---|
| `lens` | 2d-lens | `*/2` | Métricas (APDEX, rotas, telas, uso por cliente, dados, deploy) e `lens.logs.bruto`, como o coletor antigo |
| `apura` | apura-backend, apura-frontend, apura-worker | `*/5` | Logs (até 500 por container e rodada, sem as checagens de saúde) e métricas (`apura.py`): APDEX e tempo de cada tela **por cliente** (host `apura-cliente-<nº>`, grupo "2D Apura · Clientes") e worker/ERP **por grupo** (host `apura-grupo-<grupo>`, grupo "2D Apura · Grupos") |
| `pregao` | pregao-backend, pregao-frontend, pregao-watcher | `*/5` | Logs (até 500) |
| `baixar-xml` | baixar-xml e as 2 automações | `*/15` | Logs (até 1000) |
| `hub`, `alcance`, `harmonizacao`, `opti-web` | os containers de cada um | `*/30` | Só as linhas de erro (error, exception, traceback, fatal…) |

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
`vps-187`). Gatilho por produto, gravidade Média, com 3× a frequência: `nodata(/vps-187/app.log.rodada["lens"],6m)=1`;
`["apura"]` e `["pregao"]` com 15m; `["baixar-xml"]` com 45m; os de 30 min com 90m. O Lens mantém também o gatilho
dele ("Coletor de logs do Lens parado"), que continua funcionando.

**Arquivos** em `/PRODUCAO/2d-lens-monitor` (variável `ESTADO`): `zabbix-token.txt` (lido), `estado-<produto>.json`,
`pendentes-<produto>.json`, `coletor-<produto>.lock`. Endereço da API: variável `ZABBIX_URL` (padrão
`http://127.0.0.1:8080/api_jsonrpc.php`, o mesmo do coletor antigo do Lens).

**Volume:** cada linha de log vira um registro no banco do Zabbix por 7 dias. Se a saída disser "N acima do teto", o
produto escreve mais do que o teto por rodada: aumentar `max` ou passar para `filtro` (só erros) em `PRODUTOS`.

## Instalar na VPS 187

1. **Baixar o repositório** (na primeira vez; depois, `git pull`):

   ```sh
   git clone https://github.com/erickxc/observabilidade-2d.git /PRODUCAO/observabilidade-2d
   ```

2. **Testar a lógica** (não usa Docker nem Zabbix):

   ```sh
   python3 /PRODUCAO/observabilidade-2d/coletor.py --teste    # deve imprimir: ok
   ```

3. **Token:** `/PRODUCAO/2d-lens-monitor/zabbix-token.txt`, o mesmo do coletor antigo do Lens. O usuário precisa poder
   criar itens no host `vps-187` e nos hosts dos clientes do Lens (na primeira vez o coletor cria `app.log[...]`,
   `app.log.rodada[...]` e os itens do Lens que faltarem).

4. **Desligar o coletor antigo do Lens:** no `crontab -e`, apagar a linha do `coletor-logs-docker.py`. O novo começa de
   onde o antigo parou (lê o `ultimo.txt` dele), sem reenviar nada.

5. **Rodar cada produto uma vez na mão** e conferir a saída:

   ```sh
   cd /PRODUCAO/observabilidade-2d
   for p in lens apura pregao baixar-xml hub alcance harmonizacao opti-web; do python3 coletor.py $p; echo "$p: código $?"; done
   ```

   Na primeira rodada é normal aparecer "valor(es) para reenviar: Item is not in configuration cache" (itens recém-
   criados). Rode o laço de novo depois de 1 minuto: os códigos devem ser 0 e não deve sobrar nada para reenviar.

6. **Cron** (usuário no grupo `docker`):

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

7. **Gatilhos de sinal de vida** (acima). Depois, avisar o Erick para reaplicar os painéis (`painel-observabilidade.ps1
   -Aplicar` e `painel-apura.ps1 -Aplicar`): as colunas de log de cada container entram na tabela depois que os itens
   existem.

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
