# Voxtral Live : voix → texte traduit en temps réel

Déploiement de **Voxtral Mini 3B** (`mistralai/Voxtral-Mini-3B-2507`) servi par **vLLM** sur une VM GPU partagée, avec une application web qui transcrit et traduit le micro en direct.

## 1. Architecture

```
Navigateur (micro)                         VM GPU partagée (Docker Compose)
┌──────────────────┐  WebSocket   ┌───────────────────────────┐   HTTP (API OpenAI)   ┌────────────────────────┐
│ AudioWorklet     │  PCM 16 kHz  │ app (FastAPI, :8080)       │ ───────────────────► │ backend (vLLM, :8000)  │
│ → Int16, 100 ms  │ ───────────► │ 1. VAD (énergie) → segments│  /v1/audio/          │ Voxtral-Mini-3B-2507   │
│                  │ ◄─────────── │ 2. transcription           │   transcriptions     │ GPU (GPU_ID,           │
│ affiche source + │   JSON       │ 3. traduction (même modèle)│  /v1/chat/completions│  GPU_MEM_UTIL)         │
│ traduction       │              └───────────────────────────┘                       └────────────────────────┘
└──────────────────┘          ▲ exposé uniquement sur 127.0.0.1 → accès par tunnel SSH
```

Le pipeline traite chaque segment de parole ainsi :
1. Le navigateur envoie l'audio du micro par blocs de 100 ms (PCM 16 bits, 16 kHz, mono).
2. Le serveur découpe le flux en énoncés : il attend 700 ms de silence, ou coupe à 12 s maximum.
3. Il appelle `POST /v1/audio/transcriptions` (Voxtral, mode transcription) et renvoie aussitôt le texte source.
4. Il appelle `POST /v1/chat/completions` avec une consigne de traduction (Voxtral, mode texte). Les 2 phrases précédentes sont passées en contexte.
5. Le navigateur affiche la traduction et la latence mesurée.

**Pourquoi « transcription puis traduction » plutôt qu'un seul appel audio→traduction ?** Le texte source s'affiche immédiatement, ce qui donne une meilleure impression de temps réel. La transcription elle-même est plus fiable. Et l'appel de traduction est purement textuel, donc peu coûteux.

### Contraintes « GPU partagé » prises en compte

| Problème | Solution |
|---|---|
| Un seul GPU pour plusieurs utilisateurs/services | `GPU_MEM_UTIL` (par défaut 0,30, réglé pour la L40S de la VM) limite la VRAM réservée par vLLM. `GPU_ID` choisit la carte. |
| Vérifier qu'il reste de la place avant de lancer | `docker compose run --rm gpu-check` affiche la VRAM libre de chaque GPU, vue depuis un conteneur. |
| Pas de sudo sur la VM | Tout passe par `docker compose` : être membre du groupe `docker` suffit. Aucun script ni outil à installer sur l'hôte (même `ffmpeg` tourne dans un conteneur). |
| Conflits de ports avec les autres utilisateurs | `APP_PORT` et `BACKEND_PORT` se règlent dans `.env`. |
| Sécurité sur une machine partagée | Ports liés à `127.0.0.1`. vLLM est protégé par `--api-key`. L'accès passe par un tunnel SSH. |
| Saturation du GPU | `MAX_CONCURRENT_REQUESTS` (sémaphore global côté app) et `MAX_NUM_SEQS` (côté vLLM). Si la file d'une session déborde, le segment le plus ancien est abandonné pour rester en temps réel. |
| Téléchargement des poids | Service `model-download` : il télécharge le modèle dans le volume Docker `hf-cache` avant le démarrage de vLLM, une seule fois. Seuls les poids au format Mistral sont téléchargés (environ 9 Go au lieu de 18). |

## 2. Arborescence

```
.
├── docker-compose.yml     # app + services à la demande : smoke (test), convert (ffmpeg)
├── compose.gpu.yml        # backend vLLM + Voxtral, model-download, gpu-check (VM GPU)
├── compose.mock.yml       # backend = mock API OpenAI (test local sans GPU)
├── .env.example           # toute la configuration, y compris le choix du backend (COMPOSE_FILE)
├── app/                   # FastAPI + front (HTML/JS) + tools/smoke_test.py
├── vllm/Dockerfile        # vllm/vllm-openai + extras audio (mistral_common[audio], librosa)
├── mock/                  # faux vLLM : mêmes endpoints, réponses factices
└── audio/                 # fichiers de parole pour le test (non versionnés)
```

Le choix entre le backend GPU et le mock se fait dans `.env` avec `COMPOSE_FILE`. Toutes les commandes s'écrivent donc simplement `docker compose …`, sans option `-f`.

| Service | Rôle | Commande |
|---|---|---|
| `app` | App web (FastAPI + WebSocket) | démarré par `up` |
| `backend` | vLLM + Voxtral, ou le mock | démarré par `up` |
| `model-download` | Télécharge le modèle dans `hf-cache`, puis s'arrête (GPU seulement) | lancé automatiquement par `up`, ou seul avec `docker compose run --rm model-download` |
| `gpu-check` | Affiche les GPU et leur VRAM libre (GPU seulement) | `docker compose run --rm gpu-check` |
| `smoke` | Test de bout en bout sur le WebSocket | `docker compose run --rm smoke` |
| `convert` | Convertit `audio/parole.mp3` en `audio/sample.wav` (16 kHz mono) | `docker compose run --rm convert` |

## 3. Test local avec Docker (sans GPU)

Prérequis : Docker Desktop (Windows/macOS) ou Docker Engine (Linux) avec Compose v2.

```bash
cp .env.example .env
# dans .env : COMPOSE_FILE=docker-compose.yml:compose.mock.yml
docker compose up -d --build --wait   # construit, démarre et attend que tout soit sain
docker compose run --rm smoke         # test de bout en bout, code retour ≠ 0 en cas d'échec
```

`smoke` envoie un signal audio sur le WebSocket en temps réel et vérifie qu'on reçoit des traductions.

Sous Git Bash (Windows), les chemins comme `/audio/sample.wav` passés à `convert` ou `smoke` sont transformés en chemins Windows : préfixer la commande par `MSYS_NO_PATHCONV=1`. Si le port 8080 est réservé par Windows (`bind: An attempt was made to access a socket…`), changer `APP_PORT` dans `.env`.

Ouvrir ensuite `http://localhost:8080` (ou le port défini par `APP_PORT`), cliquer sur **Démarrer** et parler. Avec le mock, les textes sont factices, mais tout le reste est réel : capture micro, streaming, découpage, appels API, affichage.

Arrêt : `docker compose down`

**Résultat du test local** (Windows 11, Docker 29.8, Compose v5.5) :
```
OK: 3 segment(s) translated, latency avg 617 ms, max 621 ms
```

> Le mock permet de valider l'image, le réseau Compose, le healthcheck, le protocole WebSocket et le découpage. Il ne valide pas le modèle : celui-ci est testé sur la VM GPU (section 4).

## 4. Déploiement sur la VM GPU partagée

Prérequis, installés par l'admin : Ubuntu 22.04/24.04, pilote NVIDIA ≥ 570 (l'image vLLM v0.10 est construite sur CUDA 12.8), Docker avec Compose v2, et le [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html) configuré pour Docker. Environ 20 Go de disque libre. VRAM : environ 9,5 Go pour les poids en bf16, plus le cache KV.

**Droits nécessaires :** être membre du groupe `docker`. Pas de sudo, pas de script à exécuter.

```bash
ssh user@VM
git clone -b v1 https://github.com/EPF-MDE/F-Voxstral.git ~/F-Voxstral
cd ~/F-Voxstral

# configuration : COMPOSE_FILE pointe déjà sur le backend GPU
cp .env.example .env
sed -i "s/^VLLM_API_KEY=.*/VLLM_API_KEY=$(openssl rand -hex 24)/" .env   # ou éditer à la main

# état des GPU vu depuis Docker : vérifie le runtime NVIDIA et la VRAM libre
docker compose run --rm gpu-check
# ajuster GPU_ID / GPU_MEM_UTIL dans .env si besoin (voir le tableau plus bas)

# téléchargement du modèle (environ 9 Go, une seule fois ; peut être relancé s'il est interrompu)
docker compose run --rm model-download

# construction, démarrage, attente que vLLM et l'app soient sains
docker compose up -d --build --wait

# test de bout en bout
docker compose run --rm smoke
```

`up` lance aussi `model-download` si on a sauté l'étape : les fichiers déjà présents ne sont pas retéléchargés. Une fois les poids en place, vLLM met quelques minutes à démarrer (chargement et CUDA graphs) ; le healthcheck lui accorde 10 minutes. Pour suivre la progression : `docker compose logs -f backend`.

**Test avec de la vraie parole :** déposer un fichier dans `audio/` (par exemple `audio/parole.mp3`, envoyé avec `scp`), puis :

```bash
docker compose run --rm convert                          # audio/parole.mp3 → audio/sample.wav
AUDIO_IN=autre.m4a docker compose run --rm convert       # autre nom ou format
docker compose run --rm smoke --wav /audio/sample.wav
```

`convert` utilise l'image `linuxserver/ffmpeg`, téléchargée au premier usage. Le WAV produit appartient à root, mais il peut être supprimé, car le dossier `audio/` t'appartient.

### Accès depuis ton navigateur (tunnel SSH)

Le micro du navigateur n'est autorisé que sur `https://` ou `localhost`. Le tunnel SSH répond à cette contrainte tout en gardant l'app privée :

```bash
ssh -N -L 8080:localhost:8080 user@VM
# puis ouvrir http://localhost:8080
```

### Réglage de `GPU_MEM_UTIL` selon la carte

| GPU | VRAM | `GPU_MEM_UTIL` conseillé | Remarque |
|---|---|---|---|
| A100 / H100 80 Go | 80 Go | 0,15 à 0,2 | |
| A100 40 Go / A6000 48 Go | 40 à 48 Go | 0,3 | |
| L40S 48 Go | 46 Go utilisables | 0,3 | bf16 supporté. Carte de la VM partagée du projet. |
| L4 / A10 / RTX 4090 24 Go | 24 Go | 0,45 à 0,6 | |
| T4 16 Go | 16 Go | 0,85 | Pas de bf16 : `VLLM_EXTRA_ARGS=--dtype half`. À peine assez de place pour partager. |

Si vLLM échoue avec « No available memory for the cache blocks », augmenter `GPU_MEM_UTIL` ou réduire `MAX_MODEL_LEN` (4096 suffit pour des segments de 12 s).

## 5. Configuration (`.env`)

| Variable | Défaut | Rôle |
|---|---|---|
| `COMPOSE_FILE` | `docker-compose.yml:compose.gpu.yml` | Backend utilisé par `docker compose` : `compose.gpu.yml` (VM) ou `compose.mock.yml` (local) |
| `MODEL_NAME` | `mistralai/Voxtral-Mini-3B-2507` | Modèle servi |
| `VLLM_VERSION` | `v0.10.1.1` | Tag de l'image `vllm/vllm-openai` (support de Voxtral depuis la 0.10) |
| `VLLM_API_KEY` | `change-me` | Clé partagée entre l'app et vLLM : à remplacer sur la VM |
| `HF_TOKEN` | vide | Facultatif : limite de téléchargement plus haute sur Hugging Face |
| `GPU_ID` | `0` | Index du GPU (`docker compose run --rm gpu-check`) |
| `GPU_MEM_UTIL` | `0.30` | Fraction de VRAM réservée par vLLM |
| `MAX_MODEL_LEN` / `MAX_NUM_SEQS` | `8192` / `8` | Contexte maximum et nombre de séquences simultanées |
| `APP_PORT` / `APP_BIND` / `BACKEND_PORT` | `8080` / `127.0.0.1` / `8000` | Ports exposés sur l'hôte |
| `MAX_CONCURRENT_REQUESTS` | `4` | Nombre maximum de requêtes simultanées vers le GPU (toutes sessions confondues) |
| `VAD_RMS_THRESHOLD` | `400` | Seuil d'énergie de parole. L'augmenter si le bruit déclenche des segments. |
| `VAD_SILENCE_MS` | `700` | Durée de silence qui termine un segment. Plus bas = plus réactif, mais phrases coupées. |
| `VAD_MAX_SEGMENT_MS` | `12000` | Coupe forcée des longs monologues |

## 6. Vérifications et dépannage

| Symptôme | Cause / solution |
|---|---|
| `service "app" depends on undefined service "backend"` | `.env` absent ou sans `COMPOSE_FILE` : lancer `cp .env.example .env`. |
| `port is already allocated` | Port déjà pris (cas fréquent sur une VM partagée) : changer `APP_PORT` dans `.env`. |
| `/healthz` répond `backend_unavailable` | vLLM charge encore le modèle : consulter `docker compose logs backend`. |
| `permission denied while trying to connect to the Docker daemon socket` | L'utilisateur n'est pas dans le groupe `docker`, ou vient d'y être ajouté : se déconnecter et se reconnecter. Sinon, demander à l'admin de l'y ajouter. |
| `could not select device driver "nvidia"` | NVIDIA Container Toolkit absent ou non configuré pour Docker : à installer par l'admin. |
| `Failed to initialize NVML: Driver/library version mismatch` | Le pilote a été mis à jour (souvent par `unattended-upgrade`) sans redémarrage : le module noyau chargé (`cat /proc/driver/nvidia/version`) n'a plus la même version que les bibliothèques. Le GPU est inutilisable jusqu'au redémarrage de la VM, à demander à l'admin. Pour éviter que ça se reproduise, exclure `nvidia-` et `libnvidia-` de `Unattended-Upgrade::Package-Blacklist`. |
| Le backend reste bloqué après `Port 8000 is already in use, trying port 8001`, puis devient `unhealthy` | `.env` ancien qui définit `VLLM_PORT` : vLLM lit cette variable pour ses ports internes et se bloque. La renommer en `BACKEND_PORT` (ou recréer `.env` depuis `.env.example`). |
| `model-download` échoue (réseau, limite Hugging Face) | Le relancer : les fichiers déjà téléchargés sont conservés. Renseigner `HF_TOKEN` en cas de limite de débit. |
| CUDA out of memory au démarrage | Le GPU est occupé par d'autres utilisateurs (`docker compose run --rm gpu-check`) : baisser `GPU_MEM_UTIL`, changer `GPU_ID`, ou attendre. |
| Aucun segment ne s'affiche | Le micro est trop faible : regarder la jauge « Niveau micro » et baisser `VAD_RMS_THRESHOLD`. |
| Le bouton micro ne fait rien | Page ouverte via `http://IP_VM` au lieu de `localhost` : passer par le tunnel SSH. |
| Avertissement « GPU busy, segment dropped » | GPU saturé : réduire le nombre d'utilisateurs ou augmenter `MAX_NUM_SEQS`/`GPU_MEM_UTIL`. |

Commandes utiles :
```bash
docker compose ps                    # état et santé des conteneurs
docker compose logs -f backend       # chargement du modèle par vLLM
docker compose run --rm gpu-check    # VRAM libre
docker compose up -d app             # applique un changement de .env (recrée le conteneur)
docker compose down                  # arrêt (le volume hf-cache et les poids sont conservés)
curl -s localhost:8080/healthz
```

## 7. Références
- Tutoriel DataCamp « Voxtral de Mistral » : https://www.datacamp.com/fr/tutorial/voxtral-mistral (commande `vllm serve` avec `--tokenizer_mode/--config_format/--load_format mistral`, client OpenAI)
- Fiche modèle : https://huggingface.co/mistralai/Voxtral-Mini-3B-2507
- Documentation vLLM (API OpenAI, transcription) : https://docs.vllm.ai
