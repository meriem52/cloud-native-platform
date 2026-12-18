# ADR 0007 — Point d'entrée Gateway API avec Envoy Gateway

- Statut : accepté
- Date : 2026-12-18

## Contexte

Le trafic nord-sud du cluster kind passait par ingress-nginx, installé hors GitOps par
`scripts/kind-up.sh`, et le chart `microservice` générait des `Ingress` de classe `nginx`.
ingress-nginx n'est plus maintenu depuis mars 2026 (aucun correctif de sécurité) et l'API `Ingress`
est gelée : les fonctions avancées (délais, réécritures, répartition pondérée, TLS par listener)
y passent par des annotations propres à chaque contrôleur. Gateway API (`gateway.networking.k8s.io`)
est l'API standard qui la remplace, avec une séparation claire des rôles : l'équipe plateforme
possède la `GatewayClass` et le `Gateway` (adresses, ports, TLS), chaque service possède sa
`HTTPRoute`.

Implémentations envisagées : Envoy Gateway, NGINX Gateway Fabric, Traefik, Cilium, Istio.

## Décision

- **Envoy Gateway** (chart OCI `docker.io/envoyproxy/gateway-helm`, version épinglée v1.10.1) est
  l'implémentation retenue : conforme Gateway API (CRD v1.6.1 livrées par le chart), projet CNCF
  dédié au rôle de passerelle, data plane Envoy éprouvé, politiques étendues (rate limit, authn,
  retries) disponibles plus tard sans changer d'API. Cilium imposerait de remplacer le CNI, Istio
  un maillage complet ; NGINX Gateway Fabric et Traefik restent des alternatives valables mais
  offrent un modèle d'extension moins riche.
- Envoy Gateway est un **add-on plateforme GitOps** comme les autres (ADR 0006) :
  `deploy/platform/addons/envoy-gateway/`. Le profil `local` ajoute une `GatewayClass`
  `envoy-gateway`, un `EnvoyProxy` (service NodePort fixe 30080) et un **`Gateway` partagé
  `shopflow`** dans `envoy-gateway-system`, qui n'accepte des routes que des namespaces ShopFlow.
- Le chart `microservice` remplace `Ingress` par **`HTTPRoute`** (`httpRoute.*`) ; la clé `ingress`
  est refusée par le schéma pour qu'une valeur oubliée échoue au lieu d'être ignorée. Le TLS relève
  désormais du listener du `Gateway`, plus de chaque service.
- **Une seule définition pour tous les chemins** : `scripts/gateway-up.sh` installe, hors Argo CD
  (kind de dev, Tilt, CI), le même chart, à la même version, avec les mêmes valeurs et manifestes que
  l'Application `envoy-gateway-<cluster>` ; le nom de release identique permet à Argo CD de reprendre
  la main sans recréer les ressources.
- kind publie le port 80 de l'hôte vers le NodePort 30080 du control-plane : `http://localhost`
  continue de répondre comme avec ingress-nginx.

## Conséquences

- Plus de composant en fin de vie sur le chemin critique ; un seul point d'entrée par cluster,
  décrit dans Git et vérifié en CI (route de bout en bout, isolation par hôte, DNS calculé par
  external-dns depuis les `HTTPRoute`).
- Un cluster kind créé avant ce changement doit être recréé (`make kind-down kind-up`) : les ports
  publiés par kind ne se modifient pas à chaud.
- La NetworkPolicy de la gateway n'accepte plus que les proxys Envoy du `Gateway` `shopflow`.
- Le listener HTTPS (certificats cert-manager, Let's Encrypt) et l'exposition en `LoadBalancer` sur
  EKS relèvent du profil `aws` (J30c) ; le port 443 de kind est réservé à cet usage (NodePort 30443).
