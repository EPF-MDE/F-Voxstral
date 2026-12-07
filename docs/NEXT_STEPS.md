# Prochaines étapes

État au 7 décembre 2026.

## Où on en est

- Tout le code est sur la branche `v1`, poussée sur `origin/v1`. `main` ne contient que le commit initial.
- Le test local avec le backend simulé (mock) fonctionne : 3 segments traduits, latence moyenne d'environ 617 ms.
- **Le déploiement GPU n'a jamais été lancé.** Rien n'a encore tourné avec le vrai modèle Voxtral.
- Le dépôt GitHub a été déplacé vers `https://github.com/EPF-MDE/F-Voxstral.git`. L'ancienne URL redirige encore, mais il vaut mieux mettre à jour le remote : `git remote set-url origin https://github.com/EPF-MDE/F-Voxstral.git`.

## Étapes

### 1. Vérifier la VM

```bash
./scripts/check_vm.sh
```

Ce script ne modifie rien et n'a pas besoin de sudo. Il vérifie :

- l'OS, et si l'utilisateur a sudo ;
- la version du pilote NVIDIA. L'image vLLM v0.10 est construite sur CUDA 12.8, il faut donc un pilote ≥ 570 ;
- pour chaque GPU : la VRAM libre, la valeur de `GPU_MEM_UTIL` conseillée, et le support du bf16 (sinon il faut `VLLM_EXTRA_ARGS="--dtype half"`) ;
- les processus d'autres utilisateurs déjà présents sur le GPU ;
- Docker, Compose, le runtime NVIDIA et le NVIDIA Container Toolkit ;
- l'espace disque (environ 20 Go nécessaires) et la disponibilité des ports 8080 et 8000.

À la fin, il indique s'il faut lancer `setup_vm.sh`, ce qu'il faut corriger, ou si la VM est prête pour le déploiement.

### 2. Lancer `setup_vm.sh`, seulement si le check le demande

Sur une VM partagée, Docker est souvent déjà installé par l'admin. Sans droits sudo, c'est à l'admin de lancer le script.

Le script ne redémarre plus Docker si le runtime NVIDIA est déjà enregistré. Si un redémarrage est nécessaire et que des conteneurs tournent, il demande confirmation avant, car un redémarrage arrêterait les conteneurs des autres utilisateurs.

### 3. Déployer

Préparer d'abord un vrai fichier de parole :

```bash
ffmpeg -i parole.mp3 -ac 1 -ar 16000 sample.wav
./scripts/deploy.sh gpu sample.wav
```

Le premier démarrage prend 10 minutes ou plus, le temps de télécharger le modèle (environ 9 Go).

### 4. Tester dans le navigateur

```bash
ssh -N -L 8080:localhost:8080 user@VM
```

Ouvrir ensuite `http://localhost:8080` et tester avec le micro.

### 5. Finaliser

- Noter les latences mesurées sur GPU dans [DEPLOYMENT.md](DEPLOYMENT.md), section 4.
- Ouvrir une pull request de `v1` vers `main`.

## Limites connues

`check_vm.sh` et la nouvelle version de `setup_vm.sh` ont été vérifiés pour la syntaxe, mais n'ont pas encore été exécutés sur une vraie VM.
