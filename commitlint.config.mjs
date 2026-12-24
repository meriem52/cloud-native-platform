export default {
  extends: ["@commitlint/config-conventional"],
  rules: {
    "scope-enum": [
      2,
      "always",
      ["catalog", "orders", "inventory", "analytics", "web", "gateway", "helm", "gitops", "infra", "platform", "observability", "security", "ci", "deps", "docs", "release"],
    ],
    "body-max-line-length": [1, "always", 100],
  },
};
