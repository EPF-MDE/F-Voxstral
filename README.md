# Voxtral Live : voix → texte traduit en temps réel

Voxtral Mini 3B servi par vLLM sur une VM GPU partagée, avec une app web (FastAPI + WebSocket) qui transcrit et traduit le micro en direct.

Tout passe par `docker compose` : sur la VM, être membre du groupe `docker` suffit, sans sudo ni script.

```bash
cp .env.example .env                       # COMPOSE_FILE choisit le backend : GPU (VM) ou mock (local)
docker compose run --rm gpu-check          # VM : GPU et VRAM libre, vus depuis Docker
docker compose run --rm model-download     # VM : téléchargement du modèle (une seule fois)
docker compose up -d --build --wait        # construit, démarre, attend que tout soit sain
docker compose run --rm smoke              # test de bout en bout
```

Documentation complète : [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md)

Prochaines étapes : [docs/NEXT_STEPS.md](docs/NEXT_STEPS.md)
