# Observabilidade 2D: o que cada produto oferece

Estudo de 24/11/2026, feito só com leitura do Zabbix da VPS 187 (`http://187.77.56.125:6710`, usuário
`2d.equipe`, que lê tudo e só grava painéis) e com chamadas GET aos endereços públicos dos produtos.
Painel: **Observabilidade 2D** (id 403), uma aba por produto, montado por `painel-observabilidade.ps1` (raiz deste repositório).

Produtos no painel por enquanto: 2D Hub, Alcance, Apura, Baixar XML, Harmonização, Opti Web, Pregão.
O Lens tem painel próprio (**2D Lens**, id 401) com APDEX, telas e uso por cliente.

## 1. O que o Zabbix coleta hoje (igual para os 7)

| Fonte | O que mede | Limite |
|---|---|---|
| Sonda web do host do produto (`{$URL}`, a cada 1 min) | Código HTTP, tempo de resposta, disponibilidade 24 h; certificado TLS nos que têm domínio | Só confere o **código**: nenhum cenário exige um texto na página. Uma página de erro que responda 200 passa como "no ar" |
| Agente Docker no host `vps-187` | Por container: rodando, health, reinícios, código de saída, OOMKilled, CPU, memória, PIDs, rede | Diz se o container está vivo e quanto gasta, **não** se o trabalho dele está andando |

O histórico começa em **24/11/2026 às 09:55**. Médias de 7 ou 30 dias só fazem sentido daqui a uma semana.

Nenhum dos 7 tem rota pública de saúde: `/api/health` e `/health` responderam 404 (Apura · API: 401, pede login).
Nenhum envia métrica de uso (acessos, cliques, tempo de tela) como o Lens.

## 2. Produto por produto

Valores de 24/11/2026 entre 09:55 e 14:43 (horário de Brasília).

### 2D Hub
- **Sonda:** `https://hub.2dconsultores.com.br/entrar`.
- **Containers:** `2d-hub-api-1` (126 MB, health **healthy**), `2d-hub-postgres-1` (Postgres 18.6, 101 MB, **healthy**). Ligados desde 12/11 e 27/10, sem reinício.
- **Painel:** os dois têm healthcheck: dá para trocar a luz "rodando" por "saudável" (o Docker já testa a API e o banco).
- **Com trabalho do time do Hub:** rota de saúde pública; métricas de login e uso.

### Alcance
- **Sondas:** `https://alcance.plataforma2d.com.br/login` e uma segunda instância na VPS 77 (`77.37.126.180:5015`), que só tem a sonda (sem agente lá).
- **Container:** `alcance-app` (312 MB, 29 processos, sem healthcheck), ligado desde 27/10, sem reinício.
- **Painel:** as duas instâncias no gráfico de tempo de resposta mostram se uma está mais lenta que a outra.
- **Pergunta em aberto:** qual das duas é a de produção.

### Apura (o que mais pede atenção)
- **Sondas:** `https://apura.plataforma2d.com.br/` e a API `187:6101/api/health` (aceita 401, ou seja, só prova que o processo responde).
- **Containers:** `apura-backend`, `apura-frontend`, `apura-worker`, religados em 23/11 às 18:01.
- **Worker:** CPU entre **100% e 220%** o dia inteiro (2 núcleos ocupados), memória de 4,3 GB → 5,0 GB, com pico de **10,4 GB**.
- **Backend:** 1,8 GB → 2,7 GB, pico de **5,0 GB**. Backend e worker têm healthcheck (healthy).
- **Painel:** a régua de CPU (70/90%) do layout é por núcleo; o worker vive acima dela. Precisa de régua própria ou de saber o limite do container.
- **Risco:** memória subindo ao longo do dia + picos de 10 GB numa VPS com 38% de memória livre. Vale um gatilho de memória por container (exige escrita no host `vps-187`).
- **Com trabalho do time do Apura:** tamanho da fila do worker e tempo por tarefa (o que ele está processando e se está atrasando).

### Baixar XML
- **Sonda:** `187:5051/login`.
- **Containers:** `baixar-xml` (105 MB), `baixar-xml-automacao-pendentes` (138 MB, **750 processos**), `baixar-xml-automacao-solicitados` (171 MB, **343 processos**). Ligados desde 12/11, sem healthcheck.
- **Processos:** o número ficou parado o dia inteiro (não está crescendo hoje), mas é alto para uma automação. Normalmente é navegador headless ou processo filho que não foi encerrado. Vale perguntar ao time e acompanhar PIDs no painel.
- **Com trabalho do time:** quantos XMLs baixados, pendentes e com erro por hora: é o que diz se a automação está funcionando.

### Harmonização
- **Sondas:** `https://harmonizacao.plataforma2d.com.br/login` e `187:7000/login` (a mesma aplicação por dentro e por fora).
- **Container:** `harmonizacao-web` (1,1 GB estável, healthy), ligado desde 11/11.
- **Painel:** comparar as duas sondas separa problema do Nginx/HTTPS de problema da aplicação.

### Opti Web
- **Sonda:** `187:5030/login` (só por IP e porta; o domínio OptiMarco é outro host).
- **Container:** `opti-web` (Flask), **7,3 GB → 7,4 GB, pico de 9,7 GB**, cerca de 200 processos (pico 241), sem healthcheck, ligado desde 18/11.
- **Risco:** junto com o Apura, é quem mais consome memória da VPS. Mesmo gatilho de memória recomendado.
- **Pergunta em aberto:** se o OptiMarco (`optimarco.plataforma2d.com.br`) é o mesmo produto; se for, as duas sondas entram na mesma aba.

### Pregão
- **Sonda:** `https://pregao.plataforma2d.com.br/` (o frontend).
- **Containers:** `pregao-backend` (~700 MB), `pregao-frontend` (~9 MB), `pregao-watcher` (~25 MB), sem healthcheck.
- **Lacuna:** a sonda não passa pelo backend nem pelo watcher. Um watcher parado não aparece em lugar nenhum além da luz do container (e não há gatilho para parada limpa, só para parada com erro).
- **Com trabalho do time:** rota de saúde do backend e um "última execução" do watcher.

## 3. O que dá para fazer sem mexer em nenhum produto

| Melhoria | Onde | Precisa de escrita na configuração? |
|---|---|---|
| Luz "saudável" em vez de "rodando" para Hub (API e banco), Apura (backend e worker) e Harmonização | Painel | Não |
| Cartão de processos (PIDs) no Baixar XML e no Opti Web | Painel | Não |
| Régua de CPU própria para o worker do Apura | Painel | Não |
| Painel **Capacidade da VPS 187**: memória e CPU de todos os containers lado a lado, memória livre da VPS | Painel novo | Não |
| Painel **Certificados**: todos os domínios e dias até vencer (Pregão 34, Apura 35, Alcance 36…) | Painel novo | Não |
| Sondas exigindo um texto da página (não só o código) | Cenários web | **Sim** |
| Gatilhos: container parado (parada limpa), memória por container, PIDs | Hosts | **Sim** (o usuário `2d.equipe` não tem) |
| Logs dos containers na tabela "Logs" de cada aba: `coletor.py` (um coletor por produto) no cron da VPS 187 (instruções no README); depois, refazer o painel | VPS e itens | **Sim** (instalação na VPS; o coletor cria os itens `app.log[...]`) |

## 4. O que exige trabalho de cada time

Para ir além de "está no ar e quanto gasta", cada produto precisa publicar o que faz, como o Lens já faz
(no repositório do Lens: `server/src/monitoramento.js` e `web/src/telemetria.ts`): uma linha de log por requisição ou tarefa, lida por um
coletor que envia ao Zabbix (no repositório do Lens: `docs/MONITORAMENTO.md` §4).

| Produto | Medida mais valiosa |
|---|---|
| Apura | Fila do worker e tempo por tarefa |
| Baixar XML | XMLs baixados, pendentes e com erro por hora |
| Pregão | Saúde do backend e última execução do watcher |
| Hub | Logins e tempo de resposta da API |
| Alcance, Harmonização, Opti Web | Saúde da aplicação (rota que testa o banco) e tempo por rota |
