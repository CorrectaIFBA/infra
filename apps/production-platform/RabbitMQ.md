# RabbitMQ

O broker roda em `correcta-platforms`. O Service interno expõe AMQP 5672 e
Management 15672; não há Ingress nem DNS para o painel.

```sh
kubectl -n correcta-platforms port-forward service/rabbitmq 15672:15672
```

Abra http://127.0.0.1:15672 com o usuário e a senha do Secret
`rabbitmq-credentials` e selecione o vhost `correcta`.

A topologia (exchanges, filas quorum, retry e DLQ) é declarada pelas próprias
aplicações, não por este repositório. O worker do mailer declara
`send-transactional-mail-exchange`, `.retry` e `.dlx`, com as filas
`send-transactional-mail-command`, `.retry` e `.dlq`, e usa um login próprio,
separado do usuário administrativo.
