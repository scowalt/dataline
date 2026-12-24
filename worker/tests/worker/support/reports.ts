export type Culprit =
  | { kind: "wifi" | "wifiOrRouter" | "router" | "isp" }
  | { kind: "modemOrLine"; homeBoxAnswered: boolean | null }
  | { kind: "undetermined"; reason: "noHealthyBaseline" | "routerNeverAnswered" | "ispEdgeUnknown" | "vpn" | "notEnoughEvidence" | "phoneHotspot" };

export type Drop = { at: number; seconds: number; culprit: Culprit; kind?: "outage" | "degraded"; linkLost?: boolean | null; link?: "wifi" | "wired" | "other" };

export type Shape = {
  day?: string;
  minutes?: number;
  drops?: Drop[];
  open?: boolean;
  link?: "wifi" | "wired" | "other";
  vpn?: boolean;
  timeZone?: string;
};

const stamp = (ms: number) => new Date(ms).toISOString().replace(".000Z", "Z");

const ladder = ["router", "homeBox", "ispEdge", "internet"] as const;
const healthy = { router: 4, homeBox: 6, ispEdge: 11, internet: 18 };
const slow = { router: 90, homeBox: 210, ispEdge: 410, internet: 436 };

function brokenFrom(culprit: Culprit): number {
  switch (culprit.kind) {
    case "wifi":
    case "wifiOrRouter":
    case "router":
      return 0;
    case "modemOrLine":
      return culprit.homeBoxAnswered === true ? 2 : 1;
    case "isp":
      return 3;
    case "undetermined":
      return 2;
  }
}

function neverAnswers(culprit: Culprit, leg: (typeof ladder)[number]): boolean {
  if (culprit.kind !== "undetermined") return false;
  if (culprit.reason === "noHealthyBaseline") return true;
  return (culprit.reason === "routerNeverAnswered" && leg === "router") || (culprit.reason === "ispEdgeUnknown" && leg === "ispEdge");
}

function measurements(culprit: Culprit, degraded: boolean) {
  const from = brokenFrom(culprit);
  return {
    wifiSignalDBm: culprit.kind === "wifi" ? -81 : -52,
    legs: ladder.map((leg, index) => {
      if (neverAnswers(culprit, leg) && culprit.kind === "undetermined" && culprit.reason !== "noHealthyBaseline") {
        return { leg, medianMs: null, lossPercent: 100 };
      }
      if (index < from) return { leg, medianMs: healthy[leg], lossPercent: 0 };
      return degraded ? { leg, medianMs: slow[leg], lossPercent: 12 } : { leg, medianMs: null, lossPercent: 100 };
    }),
  };
}

function incident(start: number, drop: Drop) {
  const began = start + drop.at * 1000;
  const degraded = drop.kind === "degraded";
  const during = measurements(drop.culprit, degraded);
  const from = brokenFrom(drop.culprit);
  const times = (values: typeof healthy, index: number) => (index < from ? values[ladder[index]!] : degraded ? slow[ladder[index]!] : null);
  return {
    startedAt: stamp(began),
    endedAt: stamp(began + drop.seconds * 1000),
    kind: drop.kind ?? "outage",
    culprit: { reason: null, homeBoxAnswered: null, ...drop.culprit },
    ...(drop.link ? { link: drop.link } : {}),
    linkLost: drop.linkLost === undefined ? drop.culprit.kind === "wifiOrRouter" : drop.linkLost,
    during,
    after: {
      wifiSignalDBm: -52,
      legs: ladder.map((leg) =>
        neverAnswers(drop.culprit, leg) && !(drop.culprit.kind === "undetermined" && drop.culprit.reason === "noHealthyBaseline")
          ? { leg, medianMs: null, lossPercent: 100 }
          : { leg, medianMs: healthy[leg], lossPercent: 0 },
      ),
    },
    series: Array.from({ length: 12 }, (_, i) => {
      const offset = -15 + i * 5;
      const inside = offset >= 0 && offset < drop.seconds;
      return [offset, during.wifiSignalDBm, ...ladder.map((leg, index) => (inside ? times(healthy, index) : healthy[leg]))];
    }),
    traces: [
      {
        at: stamp(began + 12_000),
        hops: [
          { ttl: 1, address: "192.168.1.1", ms: from > 0 ? 4 : null },
          { ttl: 2, address: "198.51.100.1", ms: from > 2 ? 11 : null },
          { ttl: 3, address: null, ms: null },
        ],
      },
    ],
  };
}

export function report(shape: Shape = {}) {
  const answers = (leg: (typeof ladder)[number]) => !(shape.drops ?? []).some((drop) => neverAnswers(drop.culprit, leg));
  const start = Date.parse(`${shape.day ?? "2026-12-29"}T19:00:00Z`);
  return {
    schemaVersion: 1,
    app: "zoom",
    appVersion: "0.2.0",
    startedAt: stamp(start),
    endedAt: shape.open ? null : stamp(start + (shape.minutes ?? 47) * 60_000),
    timeZone: shape.timeZone ?? "America/New_York",
    link: shape.link ?? "wifi",
    vpn: shape.vpn ?? false,
    provider: { name: "Example ISP", asn: 64500 },
    legs: [
      { leg: "router", address: "192.168.1.1", answeredWhenHealthy: answers("router") },
      { leg: "homeBox", address: "192.168.100.1", answeredWhenHealthy: answers("homeBox") },
      { leg: "ispEdge", address: "198.51.100.1", answeredWhenHealthy: answers("ispEdge") },
      { leg: "internet", address: null, answeredWhenHealthy: answers("internet") },
    ],
    incidents: (shape.drops ?? []).map((drop) => incident(start, drop)),
  };
}

export const modemDrops: Drop[] = [
  { at: 848, seconds: 93, culprit: { kind: "modemOrLine", homeBoxAnswered: true } },
  { at: 1880, seconds: 105, culprit: { kind: "modemOrLine", homeBoxAnswered: true }, kind: "degraded" },
];
