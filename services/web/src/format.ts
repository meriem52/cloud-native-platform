const euros = new Intl.NumberFormat("fr-FR", { style: "currency", currency: "EUR" });
const percent = new Intl.NumberFormat("fr-FR", { style: "percent", maximumFractionDigits: 1 });
const day = new Intl.DateTimeFormat("fr-FR", { day: "2-digit", month: "2-digit", timeZone: "UTC" });

export const formatCents = (cents: number): string => euros.format(cents / 100);
export const formatPercent = (ratio: number): string => percent.format(ratio);
export const formatDay = (isoDay: string): string => day.format(new Date(`${isoDay}T00:00:00Z`));
