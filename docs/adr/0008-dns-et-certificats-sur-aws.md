# ADR 0008 — DNS public et certificats sur AWS : Route53, Pod Identity et Let's Encrypt DNS-01

- Statut : accepté
- Date : 2026-12-19

## Contexte

Le profil `local` des add-ons (ADR 0006) n'a besoin d'aucune identité cloud : external-dns écrit en
mémoire et cert-manager signe avec une AC interne. Sur EKS, external-dns doit publier les noms des
`HTTPRoute` dans une vraie zone DNS et cert-manager doit obtenir des certificats publics. Les deux
appellent l'API AWS : il faut leur donner une identité sans clé statique, et des droits assez étroits
pour qu'une compromission d'un de ces pods ne permette pas de détourner d'autres noms du domaine.

Plusieurs valeurs sont propres à un cluster et non à un profil : le domaine publié, le propriétaire
des enregistrements (registre TXT d'external-dns) et la région AWS.

## Décision

- **Une zone Route53 publique par cluster** (sous-domaine délégué, ex. `dev.shopflow.example.com`),
  créée par le module Terraform `platform-dns`. Les droits IAM visent cette zone et elle seule ; la
  zone parente (domaine de l'entreprise) reste hors de portée des add-ons.
- **EKS Pod Identity** (module `workload-identity`, livré en J24) lie un rôle à chaque
  ServiceAccount des charts : `external-dns/external-dns` et `cert-manager/cert-manager`. Aucune
  annotation IRSA dans les valeurs : le lien est entièrement côté AWS.
- **Moindre privilège vérifiable** :
  - cert-manager ne peut modifier que des enregistrements `TXT` nommés `_acme-challenge.*`
    (conditions IAM `route53:ChangeResourceRecordSets*`) ;
  - la ressource `*` n'est admise que pour `route53:ListHostedZones` et
    `route53:ListHostedZonesByName`, qu'AWS ne permet pas de restreindre, et seules dans leur
    statement. Le module `workload-identity` refuse tout autre usage, tests `terraform test` à l'appui.
- **Let's Encrypt en DNS-01** : deux `ClusterIssuer` (`letsencrypt-staging`, `letsencrypt-prod`) sans
  identifiant de zone, la zone étant trouvée par nom. DNS-01 permet les certificats wildcard pour le
  `Gateway` partagé et n'exige aucun port ouvert pendant la validation. La propagation est vérifiée
  auprès de résolveurs publics, pas du résolveur du VPC.
- **Trois niveaux de valeurs** dans l'ApplicationSet `platform-addons` : communes, profil, puis
  cluster (`deploy/platform/clusters/<cluster>/<add-on>.yaml`, ignoré s'il n'existe pas). Les
  manifestes restent par profil : ils ne contiennent aucune valeur propre à un cluster.

## Conséquences

- Le profil `aws` est validé en CI sans compte AWS : `scripts/platform-render.sh` rend chaque add-on
  comme Argo CD le ferait, kubeconform valide le résultat et des assertions vérifient le câblage
  (fournisseur, domaine, propriétaire TXT, ServiceAccounts attendus par Terraform, émetteurs).
- Le domaine apparaît à deux endroits (`var.domain_name` de `envs/dev` et `domainFilters` du cluster
  `aws-dev`) ; la CI vérifie qu'ils concordent.
- Après le premier `apply`, les serveurs de noms de la zone (output `dns_name_servers`) doivent être
  déclarés dans la zone parente : sans délégation, aucun certificat ne peut être émis.
- DNSSEC et la journalisation des requêtes DNS ne sont pas activés (clé KMS et journaux en
  `us-east-1`, enregistrement DS dans la zone parente) ; exceptions Checkov justifiées dans le module.
- Le cluster `aws-dev` n'est pas encore déclaré dans l'ApplicationSet, faute de cluster enregistré
  dans Argo CD ; le listener HTTPS du `Gateway` et son certificat wildcard viennent avec (J30d).
