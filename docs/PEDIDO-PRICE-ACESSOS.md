# Pedido ao time da Price: registrar os acessos no log

Preparado em 04/12/2026, para o uso da Price aparecer no painel 2D HUBBLE, como já acontece com o Lens, o Apura, o
Pregão e a Harmonização.

## Por que

Hoje o Zabbix sabe só se a Price está no ar e quanto ela gasta de memória e CPU. Não sabe:

- quantas pessoas entram por dia;
- quais telas são usadas;
- quantas páginas dão erro;
- quanto tempo cada página demora para quem usa.

O motivo: o servidor da Price (gunicorn) está com o **registro de acessos desligado**. O log só tem mensagens soltas,
como erros. Sem uma linha por acesso, não há o que contar.

## O que pedimos (passo 1, sem mexer no código)

No `docker-compose.yml` da Price, o comando do gunicorn hoje é:

```
gunicorn --bind 0.0.0.0:5005 --workers 4 --timeout 120 ...
```

Acrescentar duas opções a ele. Nos containers em produção (`price-v3` e os outros que usam gunicorn), o mesmo:

```
--access-logfile -
--access-logformat '%(h)s %(l)s %(u)s %(t)s "%(r)s" %(s)s %(b)s "%(f)s" "%(a)s" "%({x-forwarded-for}i)s" %(L)s'
```

No `command:` do compose, em forma de lista, fica assim:

```yaml
command: ["gunicorn", "--bind", "0.0.0.0:5005", "--workers", "4", "--timeout", "120",
          "--access-logfile", "-",
          "--access-logformat", "%(h)s %(l)s %(u)s %(t)s \"%(r)s\" %(s)s %(b)s \"%(f)s\" \"%(a)s\" \"%({x-forwarded-for}i)s\" %(L)s"]
```

O que cada parte faz:

- `--access-logfile -`: escreve uma linha por acesso na saída do container (o `docker logs`), de onde o coletor já lê.
- O formato é o padrão da web ("combined"). Ele acrescenta duas informações no fim:
  - o IP real de quem acessou, que vem do nginx;
  - o tempo de resposta em segundos (`%(L)s`).

Exemplo de linha:

```
172.18.0.1 - - [04/Dec/2026:08:40:12 -0300] "GET /precificacao HTTP/1.1" 200 5321 "-" "Mozilla/5.0 ..." "189.10.20.30" 0.084
```

**Impacto:** nenhum no funcionamento da Price. Ela não fica mais lenta e nada muda para o cliente. A linha não leva
senha nem dado de cliente; leva só o endereço da página.

**Depois de publicar:** o time da Price avisa o Erick. Do nosso lado basta ligar a regra de uso no coletor da Price
(`coletor.py`, a mesma do Pregão e da Harmonização). O painel passa a mostrar visitas, requisições, erros, tempo e APDEX
da Price.

## Passo 2 (opcional, depois): uso por cliente

Com o passo 1, o painel mostra o uso da Price como um todo, não por cliente. Para ver cliente por cliente, como no
Apura, a Price precisa escrever o cliente na linha. Ela já sabe o CNPJ de quem entrou.

O jeito mais simples é uma linha por acesso no `app.py`, no fim de cada requisição, com:

- o cliente;
- a tela;
- o código da resposta;
- o tempo.

Isso é uma mudança no código, e combinamos o formato com o time quando chegar a hora.

## Outro ponto para o time da Price (segurança)

O `docker-compose.yml` tem a **senha do MinIO** escrita no próprio arquivo, e o `app.py` tem a `secret_key` do Flask
fixa no código. Pedido:

1. passar as duas para variáveis de ambiente (arquivo `.env` fora do Git);
2. trocar a senha do MinIO, que já ficou exposta no histórico.
