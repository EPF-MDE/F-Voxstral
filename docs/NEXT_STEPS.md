# Prochaines étapes

État au 7 décembre 2026.

## Où on en est

- Tout le code est sur la branche `v1` du dépôt `https://github.com/EPF-MDE/F-Voxstral.git`. `main` ne contient que le commit initial.
- Le repo est cloné sur la VM partagée `vm-shared-gpu-multimedia`, dans `~/F-Voxstral`.
- **Tout passe maintenant par `docker compose`.** Sur la VM, notre utilisateur n'a pas sudo et ne peut pas exécuter de scripts, seulement utiliser Docker (groupe `docker`). Les scripts `.sh` ont été remplacés par des services compose : `model-download` (télécharge le modèle), `gpu-check` (état des GPU), `smoke` (test de bout en bout) et `convert` (conversion audio avec `ffmpeg`).
- Testé en local avec le mock : `up --wait`, `smoke` (3 segments, 633 ms en moyenne), `convert` puis `smoke --wav` (1 segment, 612 ms).
- Sur la VM : `gpu-check` et `model-download` ont réussi (modèle dans le volume `hf-cache`). **Le backend ne démarre pas** : CUDA reste bloqué à l'initialisation (voir l'incident en cours ci-dessous). Signalé à l'admin.

## État de la VM

| Élément | État |
|---|---|
| OS | Ubuntu 24.04.5 LTS, 62 Go de RAM |
| GPU | ✘ NVIDIA L40S, 46 Go, compute capability 8.9 (bf16 supporté) : visible par `nvidia-smi`, mais CUDA ne s'initialise pas (incident en cours) |
| Pilote NVIDIA | ✔ 580.196.07 (CUDA 13.0), assez récent pour l'image vLLM v0.10 (CUDA 12.8) |
| Docker / Compose | ✔ Docker 29.1.3, Compose 2.40.3, utilisable sans sudo (groupe `docker`) |
| Runtime NVIDIA / Container Toolkit | ✔ Enregistré dans Docker, toolkit 1.20.2 |
| Disque | ✔ 78 Go libres sur `/mnt/docker_img` |
| Ports 8080 et 8000 | ✔ Libres |
| sudo | Non disponible, et pas nécessaire |

### Incident en cours : CUDA bloqué à l'initialisation

Le 7 décembre 2026, `docker compose up -d --wait` échoue deux fois avec `container voxtral-live-backend-1 is unhealthy` au bout d'environ 11 minutes. Les logs de vLLM s'arrêtent après `Initializing a V1 LLM engine`, avant le chargement des poids.

Diagnostic :
- Dans un conteneur neuf, `torch.cuda.is_available()` ne revient jamais (`timeout 120` → `exit=124`). `import torch` passe.
- `/dev/nvidia0`, `/dev/nvidiactl` et `/dev/nvidia-uvm` sont présents dans le conteneur.
- `nvidia-smi` fonctionne (pilote 580.196.07) : 2051 Mio occupés par un processus invisible depuis le conteneur, GPU en P0 à 79 W pour 0 % d'utilisation. Ces 2 Go étaient déjà occupés avant nos tests.

Le problème est donc côté hôte (GPU ou pilote), pas dans vLLM ni dans notre configuration. Signalé à l'admin avec les sorties console. En attendant, le backend reste arrêté (`docker compose stop backend`).

Fausse piste écartée au passage : `.env` définissait `VLLM_PORT`, une variable que vLLM lit lui-même pour ses ports internes. Elle est renommée en `BACKEND_PORT`. Ce n'était pas la cause du blocage, mais la passer à vLLM restait risqué.

### Incident résolu : pilote mis à jour sans redémarrage

Le 5 décembre 2026 à 06:10, `unattended-upgrade` avait mis à jour le pilote NVIDIA de 580.178.04 vers 580.196.07 sans redémarrage. Le module noyau chargé ne correspondait plus aux bibliothèques (`Driver/library version mismatch`) et le GPU était inutilisable pour tous les utilisateurs. L'admin a redémarré la VM.

Pour éviter que ça se reproduise, l'admin peut exclure `nvidia-` et `libnvidia-` de `Unattended-Upgrade::Package-Blacklist` dans `/etc/apt/apt.conf.d/50unattended-upgrades`, et mettre à jour le pilote manuellement en planifiant un redémarrage.

## Étapes

### 1. Configurer `.env`

`.env.example` est déjà réglé pour la VM : backend GPU (`COMPOSE_FILE`) et `GPU_MEM_UTIL=0.30` (environ 13,8 Go réservés sur la L40S, il en reste environ 32 Go pour les autres utilisateurs). Il ne reste qu'à générer une clé API.

```bash
cd ~/F-Voxstral && git pull
cp .env.example .env
sed -i "s/^VLLM_API_KEY=.*/VLLM_API_KEY=$(openssl rand -hex 24)/" .env
```

Si `.env` existe déjà, le recréer de cette façon : il doit maintenant contenir `COMPOSE_FILE` et `BACKEND_PORT` (à la place de `VLLM_PORT`).

Sur la VM, `compose.gpu.yml` a été modifié à la main avec ce même correctif : faire `git checkout compose.gpu.yml` avant `git pull`.

### 2. Vérifier le GPU et télécharger le modèle

```bash
docker compose run --rm gpu-check        # la L40S doit apparaître avec sa VRAM libre
docker compose run --rm model-download   # environ 9 Go, une seule fois
```

### 3. Démarrer et tester

Une fois l'incident CUDA réglé par l'admin, vérifier d'abord que CUDA répond (quelques secondes) :

```bash
docker compose run --rm --no-deps --entrypoint sh backend -c 'timeout 60 python3 -c "import torch; print(torch.cuda.is_available())"; echo exit=$?'
```

Puis :

```bash
docker compose up -d --build --wait
docker compose run --rm smoke
```

Pour tester avec de la vraie parole : envoyer un fichier dans `~/F-Voxstral/audio/parole.mp3` (par `scp`), puis `docker compose run --rm convert` et `docker compose run --rm smoke --wav /audio/sample.wav`.

### 4. Tester dans le navigateur

```bash
ssh -N -L 8080:localhost:8080 userF@vm-shared-gpu-multimedia
```

Ouvrir ensuite `http://localhost:8080` et tester avec le micro.

### 5. Finaliser

- Noter les latences mesurées sur GPU dans [DEPLOYMENT.md](DEPLOYMENT.md), section 4.
- Ouvrir une pull request de `v1` vers `main`.
