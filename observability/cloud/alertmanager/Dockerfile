# Alertmanager for the AWS stack: public image + baked config. One route: the ops-agent webhook.
# Alertmanager cannot read env vars in its config, so the bearer token (OPSAGENT_WEBHOOK_TOKEN, injected from
# Secrets Manager by ECS) is written to a file at start and referenced via credentials_file. Nothing secret is baked.
#   docker buildx build --platform linux/arm64 -t <REGISTRY>/alertmanager:<SHA> --push observability/cloud/alertmanager
ARG ALERTMANAGER_VERSION=v0.28.1
FROM prom/alertmanager:${ALERTMANAGER_VERSION}
COPY alertmanager.yml /etc/alertmanager/alertmanager.yml
ENTRYPOINT ["/bin/sh", "-c", "umask 077 && printf %s \"$OPSAGENT_WEBHOOK_TOKEN\" > /tmp/webhook-token && exec /bin/alertmanager --config.file=/etc/alertmanager/alertmanager.yml --storage.path=/tmp/alertmanager"]
