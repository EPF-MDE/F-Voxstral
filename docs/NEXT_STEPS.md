# Prochaines étapes

État au 7 décembre 2026.

## Où on en est

- Tout le code est sur la branche `v1` du dépôt `https://github.com/EPF-MDE/F-Voxstral.git` (nouvelle adresse du dépôt). `main` ne contient que le commit initial.
- Le test local avec le backend simulé (mock) fonctionne : 3 segments traduits, latence moyenne d'environ 617 ms.
- Le repo est cloné sur la VM partagée `vm-shared-gpu-multimedia`, dans `~/F-Voxstral`.
- **Le déploiement GPU n'a pas encore été lancé.** La VM est bloquée par un problème de pilote NVIDIA (voir ci-dessous).

## Résultat de `check_vm.sh` sur la VM

| Élément | État |
|---|---|
| OS | Ubuntu 24.04.5 LTS, 62 Go de RAM |
| sudo | ✘ Non disponible pour notre utilisateur |
| Docker / Compose | ✔ Docker 29.1.3, Compose 2.40.3, utilisable sans sudo |
| Runtime NVIDIA / Container Toolkit | ✔ Enregistré dans Docker, toolkit 1.20.2 |
| Disque | ✔ 78 Go libres sur `/mnt/docker_img` |
| Ports 8080 et 8000 | ✔ Libres |
| **Pilote NVIDIA** | **✘ Bloquant : `Driver/library version mismatch`** |

**`setup_vm.sh` n'est pas nécessaire** sur cette VM : Docker et le NVIDIA Container Toolkit sont déjà installés.

### Blocage : pilote mis à jour sans redémarrage

Le 5 décembre 2026 à 06:10, `unattended-upgrade` a mis à jour le pilote NVIDIA de 580.178.04 vers 580.196.07. La VM n'a pas redémarré depuis le 30 novembre : le module noyau chargé est donc encore le 580.178.04, alors que les bibliothèques sont en 580.196.07. `nvidia-smi` échoue, et le GPU est inutilisable pour tous les utilisateurs de la VM.

**Action :** demander à l'admin de redémarrer la VM. Pour éviter que ça se reproduise, il peut exclure `nvidia-` et `libnvidia-` de `Unattended-Upgrade::Package-Blacklist` dans `/etc/apt/apt.conf.d/50unattended-upgrades`, et mettre à jour le pilote manuellement en planifiant un redémarrage.

Le pilote 580 est assez récent pour l'image vLLM v0.10 (CUDA 12.8) : une fois la VM redémarrée, rien d'autre n'est à installer.

## Étapes

### 1. Après le redémarrage, relancer le check

```bash
cd ~/F-Voxstral && git pull
./scripts/check_vm.sh
```

Le check donnera alors le modèle de GPU, la VRAM libre, la valeur de `GPU_MEM_UTIL` conseillée et le support du bf16.

### 2. Ajuster `.env`

Selon le résultat du check : `GPU_ID`, `GPU_MEM_UTIL`, et `VLLM_EXTRA_ARGS="--dtype half"` si le GPU ne gère pas le bf16. Les valeurs par défaut des ports conviennent.

### 3. Déployer

Préparer d'abord un vrai fichier de parole :

```bash
ffmpeg -i parole.mp3 -ac 1 -ar 16000 sample.wav
./scripts/deploy.sh gpu sample.wav
```

Le premier démarrage prend 10 minutes ou plus, le temps de télécharger le modèle (environ 9 Go).

### 4. Tester dans le navigateur

```bash
ssh -N -L 8080:localhost:8080 userF@vm-shared-gpu-multimedia
```

Ouvrir ensuite `http://localhost:8080` et tester avec le micro.

### 5. Finaliser

- Noter les latences mesurées sur GPU dans [DEPLOYMENT.md](DEPLOYMENT.md), section 4.
- Ouvrir une pull request de `v1` vers `main`.
