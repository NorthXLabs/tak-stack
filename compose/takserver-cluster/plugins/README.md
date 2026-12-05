# Plugins

Put TAK Server plugin jars here, with any `<plugin class name>.yaml` settings files, and start the plugin manager:

```sh
docker compose --profile plugins up -d
```

The plugin manager copies them in each time it starts. Restart it after adding or changing a plugin: `docker compose restart plugins`.
