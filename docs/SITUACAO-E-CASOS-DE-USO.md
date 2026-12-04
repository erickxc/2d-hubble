# 2D HUBBLE: a ideia, a situação de cada serviço e o que fazer em cada caso

Retrato de **03/12/2026, às 10:45**, atualizado em **04/12/2026, às 08:40**. Os números saem da leitura do Zabbix da
VPS 187. A única mudança feita no Zabbix foi a do alerta de memória (seção 4.3), em 04/12. Ele substitui o resumo do topo do [PENDENCIAS.md](PENDENCIAS.md), que ainda descreve a situação de 02/12,
antes de os admins rodarem os instaladores.

Partes do documento:

1. [A ideia do projeto](#1-a-ideia-do-projeto)
2. [Como funciona](#2-como-funciona)
3. [Situação de cada serviço](#3-situação-de-cada-serviço)
4. [Casos de uso: o que fazer quando algo acontece](#4-casos-de-uso-o-que-fazer-quando-algo-acontece)
5. [O que falta, por ordem de importância](#5-o-que-falta-por-ordem-de-importância)

---

## 1. A ideia do projeto

### O problema

A 2D tem mais de 20 produtos espalhados em duas máquinas (as VPS 187 e 77). Antes do HUBBLE:

- ninguém sabia que um produto tinha caído até um cliente reclamar;
- os erros ficavam escondidos dentro dos containers, e só quem entrava na VPS conseguia lê-los;
- não havia como saber qual produto estava consumindo a memória da máquina;
- não havia número de uso: quantas pessoas entram, quanto tempo cada tela demora, qual cliente usa o quê.

### O objetivo

**Um lugar só onde qualquer pessoa da 2D responde, em poucos segundos, quatro perguntas:**

| Pergunta | Onde responder |
|---|---|
| Tem algo com problema agora? | Aba **Agora** do painel |
| Como está este produto? | Aba **Produtos** |
| Como este cliente está usando? | Aba **Clientes** |
| As máquinas aguentam? O próprio monitoramento está funcionando? | Aba **Servidores** |

Além do painel, o Zabbix **abre um alerta sozinho** quando algo sai do normal, para que o problema seja visto antes do
cliente.

### Decisões que guiam o projeto

- **Um Zabbix só, na VPS 187, vigiando a 187 e a 77.** Não há Grafana nem outra ferramenta de painel.
- **Um painel só (2D HUBBLE), com poucas abas e poucos números por aba**, em linguagem comum. Cada informação aparece em
  um lugar só, sem repetição entre painéis.
- **Um coletor por produto**, cada um com a sua frequência, porque cada produto escreve o log de um jeito.
- **Memória:** container acima de 8 GB é só um **aviso**. **Incidente** é a VPS inteira ficar sem memória (90% = Alta,
  95% = Desastre).
- **Monitorar não pode atrapalhar os produtos:** nada de parar ou reiniciar container pelo monitoramento; os bancos são
  lidos por um usuário que só vê estatísticas (`zbx_monitor`), nunca os dados dos clientes.
- **Baixar XML e Virada ficam fora** do monitoramento, por decisão.
- **O repositório é público:** nunca entra senha, token ou chave nele.

---

## 2. Como funciona

### As três fontes de dados

| Fonte | O que traz | Exemplo |
|---|---|---|
| **Sondas** (o Zabbix acessa o site de fora, a cada minuto) | Se o site responde, em quanto tempo, quantos dias faltam para o certificado vencer, e se a página certa apareceu (texto obrigatório) | "Price no ar, 0,03 s" |
| **Agente do Zabbix** (instalado nas duas VPS) | CPU, memória, disco e situação de cada container e da máquina; estatísticas dos bancos | "opti-web usando 8,2 GB" |
| **Coletores** (`coletor.py`, no cron de cada VPS) | As linhas de erro dos logs, o número de erros, o sinal de vida de cada rodada e as métricas de uso de quem registra (Lens, Apura, Pregão, Harmonização) | "Evolution: 2.075 linhas de erro na última hora" |

### Os alertas

| Alerta | Gravidade | Quando abre |
|---|---|---|
| Site fora do ar | Alta | Duas sondas seguidas falham |
| Site lento | Média | Média de resposta acima de 5 s em 10 min |
| Muitos erros nos logs | Média | 10 ou mais linhas de erro em 30 min |
| Coletor de logs parado | Média | Nenhuma rodada em 3 vezes a frequência do cron |
| Container parado (só VPS 187) | Alta | O container parou ou sumiu |
| Memória alta de um container | Aviso | Acima de 8 GB |
| VPS sem memória | Alta / Desastre | 90% em uso por 10 min / 95% por 5 min |
| Banco DW fora do alcance da 187 | Alta | 4 minutos sem alcançar a porta do banco |
| Certificado vencendo | conforme o template | Poucos dias para vencer |

---

## 3. Situação de cada serviço

**Resumo:** os instaladores das duas VPS já foram rodados. As sondas, os agentes e os 16 coletores estão funcionando.
Há **4 alertas abertos** e alguns pontos cegos.

**Atualização de 04/12/2026, às 08:40:**

- **Evolution:** o WhatsApp está barrando o número **`2d-leitura`** por excesso de pedidos (`rate-overlimit`).
  - Erros: 7.099 no dia 02/12, desde as 15:29, quando o coletor começou; 25.723 no dia 03/12; 11.794 até as 08h de 04/12.
  - Quatro mensagens se repetem quase sempre juntas, uma vez por tentativa barrada: `rate-overlimit`, "Internal Server
    Error" e "An internal server error occurred", que saem da biblioteca do WhatsApp (`baileys`), e o erro de
    inicialização do canal (`ChannelStartupService`).
  - Risco: o WhatsApp bloquear o número. Quem usa a instância `2d-leitura` está chamando o Evolution vezes demais.
- **Apura, 03/12:** às 12:53, 13:36 e 13:52 o worker, e às 12:53 também o frontend, foram **recriados, não derrubados**:
  - saída sem erro (código 0);
  - sem falta de memória;
  - contador de reinícios zerado.

  Isso é sinal de atualização do Apura. O site ficou fora uns 2 minutos na primeira vez.
- **Metabase:** foi **removido** da VPS 77. Nenhum dos três containers dele existe (`metabase`, `metabase-db`,
  `metabase-nginx`), e a porta 3050 não responde nem de fora. O "200" que aparece num dos itens é um valor antigo
  parado. Falta o admin confirmar que foi de propósito; aí o host sai do Zabbix.
- **Lens, uso por tela:** **não há defeito.** As medidas chegam sempre que alguém usa a tela. As que nunca receberam dado
  são de telas e cálculos que ninguém usou desde que o monitoramento começou:
  - Configuração;
  - os objetivos Proteger e Competir, e as premissas;
  - a duração das atualizações.

  Em 03/12 só a Quality usou o Lens, das 10:22 às 10:46.
- **Alerta de memória:** abria e fechava cerca de 100 vezes por dia, porque a memória do apura-worker e do opti-web
  oscila em volta dos 8 GB. Foi corrigido (veja 4.3).
- **Containers da 77 sem coletor de logs:** existem na 77 e não têm coletor. São eles:
  - `opti_web-flask-app-1`, `opti_web-watchdog-etl-opti-1`, `watch_raptor_opti`, `importar_gaxweb_opti`;
  - `alcance`, `harmonizacao-web`;
  - `controle_att_bi`, `controle_att_bi_scheduler`;
  - `servidor-http`, `phev-old`, `redisinsight`, `portainer`.

  **Decidido em 04/12:**
  - **Ganham coletor:**
    - OptiMarco (`opti-77`, no host `2d-optimarco`);
    - Alcance da 77 (`alcance-77`, no host `2d-alcance-77`);
    - Harmonização: o uso passa a ser medido na 77, porque o site público aponta para ela. A cópia da 187 fica só com os
      erros (`harmonizacao-187`).
  - **Ficam fora do monitoramento:** Controle BI, phev, servidor-http, redisinsight e portainer.
  - **Raptor:** o coletor passa a ler só `raptor` e `file_server_raptor`.

  No Zabbix, os itens e os alertas de erro já foram criados. Falta os admins da 77 e da 187 rodarem de novo os scripts,
  no mesmo dia (veja ADMIN-VPS77.md e ADMIN-VPS187.md).

Legenda: **OK** = sem problema; **Atenção** = funciona, mas tem algo a resolver; **Problema** = fora ou quebrado.

### VPS 187

| Serviço | Situação | Site (24 h) | Erros nos logs (24 h) | Uso medido? | O que falta |
|---|---|---|---|---|---|
| **2D Lens** | **Atenção** | No ar, 0,01 s | 31 (21 às 8h, depois 5 por hora) | Sim: visitas, requisições, APDEX. Por tela: **não chega** | 65 medidas de uso por tela nunca receberam dado (52 da Quality, 13 do Lens). O log não diz qual cliente fez cada acesso |
| **Apura** | OK | 99,7% (caiu às 09:14 e voltou) | 20, todos às 8h | Sim, por cliente e por grupo | Métricas da fila do worker (time do Apura). Documentação da API aberta na porta 6101 |
| **Pregão** | OK | 100% | 0 | Sim (sem uso hoje) | Rota de saúde do backend e "última execução" do watcher (time do Pregão) |
| **Harmonização** | OK | 100% | 0 | Sim (sem uso hoje) | — |
| **2D Hub** | OK (resolvido hoje) | 100% | 2.554, mas **zero desde as 9h** | Não | Os erros eram do próprio monitoramento procurando bancos que não existem; corrigido às 08:11 |
| **Alcance** | OK | 100% (187 e 77) | 0 | Não | Decidir qual das duas instâncias é a de produção |
| **Opti Web** | **Atenção** | 100% | 56 (10 só na última hora) | Não | Alerta aberto: container acima de 8 GB desde 10:04. Erros subindo desde as 9h |
| **Evolution 2D** (WhatsApp) | **Problema** | 100% | **17.515**, subindo: 2.075 só na última hora | Não | Alerta aberto desde 08:30. O erro é "Internal Server Error" na biblioteca do WhatsApp (baileys): provavelmente sessão do WhatsApp com problema |
| **2Decide, OptiMarco, Controle BI** | OK | 100% | sem coletor | Não | — |

### VPS 77

| Serviço | Situação | Site (24 h) | Erros nos logs (24 h) | Uso medido? | O que falta |
|---|---|---|---|---|---|
| **Price** (Price, Price v3, Dashboard) | **Atenção** | 100%, 0,01–0,03 s | 4 | **Não** | A Price v3 travou por falta de memória às 08:32 e 08:34. A Price não registra acessos, então não há número de uso |
| **Metabase** | **Problema** | 0% | 0 | Não | Alerta "fora do ar" aberto desde 01/12 15:25. A sonda principal não conecta (tempo esgotado na porta 3050) e o container `metabase` não existe mais na VPS. Uma segunda medição diz 200: as duas se contradizem. **Confirmar com o admin da 77 se o Metabase ainda deve existir** |
| **MinIO** | OK | 100% | 0 | Não | Senha do MinIO escrita no repositório da Price |
| **Raptor / File server Raptor** | OK | 100% | 19 (2 a 3 por hora) | Não | Acompanhar |
| **578 / 578 API** | Atenção | 99,9% / 100% | 1 | Não | A sonda da API responde 404: o painel mostra "Fora", embora ela esteja no ar |
| **Controle DARJ / DARJ v2** | OK | 99,9% / 100% | 9 | Não | — |
| **Book Tevah** | OK | 100% | 0 | Não | — |
| **2D Acessos API** | Atenção | 100% | 0 | Não | A sonda responde 404: endereço da sonda provavelmente errado |

### Máquinas, bancos e o próprio monitoramento

| Item | Situação | Detalhe |
|---|---|---|
| **VPS 187** | OK | 59% da memória em uso, CPU 6% |
| **VPS 77** | Atenção | Reiniciou às 08:38, depois de CPU acima de 90% e consultas lentas no DW. Agora 30% de memória, CPU 8%. Alerta leve aberto ("descrição do sistema mudou", efeito do reinício) |
| **Banco DW (77)** | OK | Alcançável pela 187; tamanho e desempenho geral chegam. 24 medidas por banco nunca chegaram |
| **Banco do 2D Hub e do Zabbix (187)** | OK | — |
| **Coletores (16)** | OK | Todos rodaram nos últimos 10 minutos |
| **Agentes** | OK | 187 e 77 respondendo. Na 77, a saúde de 30 containers não é lida (tempo esgotado) |
| **HTTPS do Zabbix** | **Falta** | O Zabbix segue em `http://` na porta 6710; o endereço `monitor.plataforma2d.com.br` ainda não existe no DNS |
| **Painéis antigos** (403, 404, 405) | Falta apagar | Continuam no Zabbix; tudo deles já está no HUBBLE |

---

## 4. Casos de uso: o que fazer quando algo acontece

Cada caso diz **como aparece**, **o que olhar** e **o que fazer**, e quem resolve.

### 4.1 Um site caiu

- **Como aparece:** alerta "*Produto* fora do ar" (Alta); cartão vermelho na aba Agora e na aba Produtos.
- **O que olhar:**
  1. Aba Produtos → o produto: o container está rodando? A memória disparou antes da queda?
  2. Aba Servidores: a VPS inteira está sem memória ou com CPU no limite? Se vários sites caíram juntos, o problema é a
     máquina, não o produto.
  3. "Últimos erros" do produto: a última linha antes da queda costuma dizer o motivo.
- **O que fazer:** se for o produto, avisar o time dele com o horário e a linha de erro. Se for a máquina, avisar o admin
  da VPS. O monitoramento não reinicia nada.
- **Exemplo real:** Apura, Apura API, frontend e worker caíram juntos às 09:14 e voltaram sozinhos.

### 4.2 Muitos erros nos logs

- **Como aparece:** alerta "Muitos erros nos logs: *produto*" (Média); gráfico de erros subindo na aba Agora.
- **O que olhar:** a tabela "Últimos erros" do produto. Ver se é sempre a mesma mensagem (um problema só, repetido) ou
  várias diferentes. Ver se começou num horário que coincide com outro evento (reinício, deploy, queda da VPS).
- **O que fazer:** mandar ao time do produto as 2 ou 3 linhas mais repetidas, com o horário em que começou.
- **Exemplo real:** Evolution 2D, desde 08:30, "Internal Server Error" na biblioteca do WhatsApp, mais de 2 mil linhas por
  hora.
- **Cuidado:** às vezes o erro é do próprio monitoramento, e não do produto. Exemplo real: no 2D Hub, o Zabbix procurava
  bancos que não existem e enchia o log; foi corrigido no `zabbix-alertas-e-hosts.ps1`.

### 4.3 Container com memória alta

- **Como aparece:** alerta "Memória alta: *container* acima de 8 GB" (Aviso).
- **O que olhar:** aba Servidores → memória por produto. A memória sobe aos poucos ao longo do dia (vazamento) ou deu um
  salto (tarefa pesada)? A VPS ainda tem folga?
- **O que fazer:** **é aviso, não incidente.** Anotar e avisar o time do produto. Só vira urgência se a VPS inteira
  passar de 90%.
- **Regra do alerta (desde 04/12/2026):** só abre com **5 minutos seguidos acima de 8 GB** e só fecha com **10 minutos
  seguidos abaixo de 7 GB**. Antes, abria e fechava a cada vez que a memória cruzava os 8 GB, cerca de 100 vezes por
  dia. A regra está no `zabbix-alertas-e-hosts.ps1`, seção 8.
- **Exemplo real:** opti-web acima de 8 GB desde 10:04, com a 187 em 59%.

### 4.4 A VPS está ficando sem memória

- **Como aparece:** alerta Alta (90% por 10 min) ou Desastre (95% por 5 min).
- **O que olhar:** aba Servidores → qual produto cresceu.
- **O que fazer:** avisar o admin da VPS na hora. Acima de 95%, o sistema começa a matar processos e os produtos travam.
- **Exemplo real (VPS 77, hoje):** às 08:32 e 08:34 a Price v3 teve processos mortos por falta de memória, minutos antes
  de a VPS reiniciar às 08:38.

### 4.5 Um coletor parou

- **Como aparece:** alerta "Coletor de logs parado: *produto*" (Média); as tabelas de erro e de uso param de atualizar.
- **O que olhar:** aba Servidores. Se todos os coletores de uma VPS pararam juntos, o cron parou ou o Zabbix ficou fora do
  ar. Se só um parou, olhar o arquivo `/PRODUCAO/2d-lens-monitor/coletor-<produto>.log` na VPS.
- **O que fazer:** admin da VPS confere o cron e o arquivo de saída. A saída 2 significa token recusado ou Zabbix
  indisponível.

### 4.6 Um container sumiu ou mudou de nome

- **Como aparece:** cartões do produto vazios; itens do Zabbix com o aviso "não existe"; site fora do ar.
- **O que fazer:** perguntar ao admin da VPS se o produto foi desligado de propósito. Se foi, desativar o host no Zabbix
  e tirar o produto do coletor e do painel (veja 4.11, no sentido inverso). Se não foi, é queda: tratar como 4.1.
- **Exemplo real:** Metabase, desde 01/12.

### 4.7 Lentidão

- **Como aparece:** alerta "*Produto* lento" (média acima de 5 s em 10 min); gráfico de tempo subindo.
- **O que olhar:** a CPU do produto e da VPS no mesmo horário; o banco DW (aba Servidores, "pior leitura do banco");
  no Lens e no Apura, o APDEX e o tempo por tela na aba Clientes.
- **O que fazer:** se a CPU da VPS ou o DW estavam no limite, avisar o admin. Se só o produto está lento, avisar o time.

### 4.8 Um cliente reclama

- **O que olhar:** aba Clientes → o cliente (Lens e Apura): visitas, erros, APDEX e tempo por tela no horário da
  reclamação. Depois, aba Agora no mesmo horário, para ver se houve queda geral.
- **O que fazer:** com o horário e os números, dizer ao cliente se foi algo nosso e o que aconteceu.
- **Limite atual:** só funciona para Lens e Apura. A Price e os outros não registram quem acessou.

### 4.9 O banco DW ficou fora do alcance

- **Como aparece:** cartão do DW vermelho na aba Agora; alerta "Banco DW (77) fora do alcance da VPS 187" (Alta).
- **Impacto:** o Lens e outros produtos que leem o DW param de atualizar ou mostram erro.
- **O que fazer:** avisar o admin da 77 na hora; conferir se a VPS 77 está no ar (aba Servidores).

### 4.10 Certificado perto de vencer

- **Como aparece:** cartão Certificado na aba Produtos com poucos dias; alerta do template.
- **O que fazer:** avisar o admin da VPS para renovar. A leitura dos certificados é uma vez por dia, às 05h.

### 4.11 Incluir um produto novo

1. **No `coletor.py`:** uma linha em `PRODUTOS`.
2. **No cron da VPS:** uma linha nova (admin).
3. **No `zabbix-alertas-e-hosts.ps1`:** o produto em `$PRODUTOS` e `$RODADA`, depois `-Aplicar`.
4. **No painel:** o nome em `$ATIVOS` (`painel-observabilidade.ps1`) e uma linha em `$PRODUTOS` (`comum.ps1`), depois
   `-Aplicar`.
5. **Para ter uso** (visitas, telas, clientes): o produto precisa escrever uma linha por acesso no log, como o Lens faz.

### 4.12 Um token venceu

- **Token do painel** (`zabbix-token-vps.txt`) ou **de admin** (`zabbix-token-admin.txt`, vence em 01/01/2027): gerar
  outro no Zabbix (Usuários → Tokens da API), copiar e gravar no arquivo em `%LOCALAPPDATA%\2d-lens-monitor\`. Nunca
  colar o token em conversa nem no repositório.
- **Token dos coletores** (na VPS, `/PRODUCAO/2d-lens-monitor/zabbix-token.txt`): todos os coletores param e abrem o
  alerta de coletor parado (caso 4.5). O admin grava o token novo no arquivo.

---

## 5. O que falta, por ordem de importância

### Agora (está afetando algo)

| # | O quê | Por quê | Quem |
|---|---|---|---|
| 1 | **Evolution 2D:** o WhatsApp está barrando a instância `2d-leitura` por excesso de pedidos | Mais de mil erros por hora desde 02/12; risco de o número ser bloqueado | Quem usa a instância `2d-leitura`: reduzir a frequência das chamadas |
| 2 | **Metabase:** foi removido da 77; confirmar que foi de propósito | Alerta Alta falso aberto desde 01/12; tira a atenção dos alertas reais | Admin da 77 confirma; o Erick desativa o host |
| 3 | **Memória da VPS 77 e da Price v3** | A Price travou por falta de memória hoje cedo, e a VPS reiniciou | Admin da 77 / time da Price |

### Próximas (para o painel ficar completo)

| # | O quê | Por quê | Quem |
|---|---|---|---|
| 4 | ~~Lens: uso por tela não chega~~ | Conferido em 04/12: não é defeito. São telas que ninguém usou ainda | — |
| 5 | **Price: registrar os acessos** | Sem isso não há número de uso da Price. Pedido pronto em [PEDIDO-PRICE-ACESSOS.md](PEDIDO-PRICE-ACESSOS.md): duas opções no comando do gunicorn, sem mexer no código | Time da Price; depois o Erick liga a regra de uso no coletor |
| 6 | **Lens: registrar o cliente no log de acesso** | A rota sai como `/api/:empresa/...`, sem dizer qual cliente | Decisão pendente / time do Lens |
| 7 | **Sondas que respondem 401/404 aparecem como "Fora"** (Apura API, 578 API, 2D Acessos API) | O painel mostra vermelho para algo que está no ar | Erick (régua do painel e endereço da sonda da 2D Acessos) |
| 8 | **Cartão Certificado com "Sem permissão"** nos sites sem HTTPS | Poluição visual | Erick (painel) |
| 9 | **Saúde dos 30 containers da 77** (tempo esgotado) e **24 medidas por banco do DW** | Pontos cegos na 77 | Erick / admin da 77 |
| 10 | **Gatilho de container parado na 77** | Hoje só a 187 avisa quando um container some (foi assim que o Metabase passou despercebido) | Erick, pela API |
| 11 | **Alerta duplicado do coletor do Lens** ("Coletor de logs do Lens parado há 10 min", antigo, junto com o novo) | Pode abrir dois alertas para a mesma coisa | Erick, pela API |

### Segurança

| # | O quê | Quem |
|---|---|---|
| 12 | **HTTPS no Zabbix:** criar o DNS `monitor.plataforma2d.com.br`, gerar o certificado e fechar a porta 6710. Hoje senhas e tokens passam sem criptografia | Admin da 187 |
| 13 | **Fechar a documentação da API do Apura** (porta 6101 `/docs`, aberta a qualquer um, confirmado hoje) | Time do Apura / admin da 187 |
| 14 | **Price:** tirar do repositório a senha do MinIO e a `secret_key` do Flask, e trocar a senha | Time da Price |

### Limpeza

| # | O quê | Quem |
|---|---|---|
| 15 | Apagar os painéis antigos 403, 404 e 405 (com cópia antes) | Erick |
| 16 | Tirar do repositório do Lens os arquivos antigos de monitoramento (o coletor novo já roda) | Erick |
| 17 | Alertas de CPU e memória duplicados na 187 (template 2D · VPS e template Linux) | Erick, se incomodar |
| 18 | Métricas próprias do Apura (fila do worker, tarefas por hora) | Time do Apura |
