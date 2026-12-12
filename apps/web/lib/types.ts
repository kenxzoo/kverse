export type Status = "INSTALLING" | "INSTALL_FAILED" | "OFFLINE" | "STARTING" | "RUNNING" | "STOPPING" | "ERROR";

export interface LiveStats {
  cpu: number;
  memBytes: number;
  memLimit: number;
  netRx: number;
  netTx: number;
  diskBytes: number;
  ts: number;
}

export interface ServerDTO {
  id: string;
  shortId: string;
  name: string;
  description: string | null;
  status: Status;
  suspended: boolean;
  ownerId: string;
  limits: { memoryMb: number; swapMb: number; cpuPercent: number; diskMb: number };
  node: { id: string; name: string; location: string; online: boolean };
  egg: { id: string; name: string };
  address: { host: string; port: number } | null;
  variables: { id: string; name: string; description: string | null; envKey: string; rules: any; editable: boolean; value: string }[];
  stats: LiveStats | null;
  createdAt: string;
}

export interface Me {
  id: string;
  email: string;
  username: string;
  role: "ADMIN" | "USER";
  totpEnabled: boolean;
}
