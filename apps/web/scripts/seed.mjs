// Mengisi lokasi default dan egg bawaan. Idempoten: yang sudah ada tidak diubah.
import { PrismaClient } from "@prisma/client";

const prisma = new PrismaClient();

const eggs = [
  {
    name: "Node.js (Bot WhatsApp)",
    description: "Bot WhatsApp / aplikasi Node.js. Unggah file lewat tab File atau isi GIT_REPO.",
    dockerImage: "node:20-bookworm-slim",
    startup: "if [ \"$AUTO_UPDATE\" = \"1\" ] && [ -d .git ]; then if command -v git >/dev/null 2>&1; then git pull; else echo 'AUTO_UPDATE dilewati: image ini tidak punya git'; fi; fi; if [ -n \"$NODE_PACKAGES\" ]; then npm install $NODE_PACKAGES; fi; if [ -n \"$UNNODE_PACKAGES\" ]; then npm uninstall $UNNODE_PACKAGES; fi; if [ -f package.json ]; then npm install --no-audit --no-fund; fi; if [ -n \"$CUSTOM_ENVIRONMENT_VARIABLES\" ]; then IFS=';'; set -f; for line in $CUSTOM_ENVIRONMENT_VARIABLES; do line=$(printf '%s' \"$line\" | sed 's/^ *//;s/ *$//'); if [ -n \"$line\" ]; then export \"$line\"; fi; done; set +f; unset IFS; fi; exec ${CMD_RUN:-npm start}",
    stopType: "SIGNAL",
    stopValue: "SIGTERM",
    startupDoneRegex: null,
    installImage: "alpine:3.20",
    installScript: [
      "set -e",
      "cd /mnt/server",
      "if [ -n \"$GIT_REPO\" ] && [ ! -d .git ]; then",
      "  apk add --no-cache git >/dev/null",
      "  if [ -n \"$GIT_BRANCH\" ]; then git clone --depth 1 --branch \"$GIT_BRANCH\" -- \"$GIT_REPO\" /tmp/repo; else git clone --depth 1 -- \"$GIT_REPO\" /tmp/repo; fi",
      "  cp -a /tmp/repo/. /mnt/server/",
      "fi",
      "if [ ! -f package.json ] && [ -z \"$GIT_REPO\" ]; then",
      "  echo '{\"name\":\"kenverse-bot\",\"version\":\"1.0.0\",\"private\":true,\"main\":\"index.js\",\"scripts\":{\"start\":\"node index.js\"}}' > package.json",
      "  if [ ! -f index.js ]; then echo \"console.log('Halo dari kenverse! Unggah bot kamu lewat tab File.'); setInterval(() => {}, 1 << 30);\" > index.js; fi",
      "fi",
      "echo 'Instalasi selesai.'",
    ].join("\n"),
    fileDenylist: [],
    variables: [
      { name: "Perintah start", description: "Sama seperti CMD_RUN di Pterodactyl. Default npm start (menjalankan script start di package.json).", envKey: "CMD_RUN", defaultValue: "npm start", rules: { type: "string", required: true, regex: "^[A-Za-z0-9 _./:=@-]{1,200}$" }, userViewable: true, userEditable: true },
      { name: "Auto update (git pull)", description: "1 = git pull setiap start. Butuh folder .git dan git; image ini tidak punya git, jadi hanya menampilkan pesan.", envKey: "AUTO_UPDATE", defaultValue: "0", rules: { type: "enum", required: true, options: ["0", "1"] }, userViewable: true, userEditable: true },
      { name: "Paket npm tambahan", description: "Dipasang (npm install) setiap start. Contoh: axios discord.js", envKey: "NODE_PACKAGES", defaultValue: "", rules: { type: "string", required: false, regex: "^[A-Za-z0-9@._/ :=^~+-]{1,500}$" }, userViewable: true, userEditable: true },
      { name: "Paket npm dihapus", description: "Dihapus (npm uninstall) setiap start. Contoh: axios", envKey: "UNNODE_PACKAGES", defaultValue: "", rules: { type: "string", required: false, regex: "^[A-Za-z0-9@._/ :=^~+-]{1,500}$" }, userViewable: true, userEditable: true },
      { name: "Variabel environment", description: "Format KEY=nilai dipisah titik koma, contoh: BOT_TOKEN=abc;OWNER_ID=123", envKey: "CUSTOM_ENVIRONMENT_VARIABLES", defaultValue: "", rules: { type: "string", required: false, regex: "^[\\x20-\\x7E]{1,4000}$" }, userViewable: true, userEditable: true },
      { name: "Repo Git (opsional)", description: "URL https untuk di-clone saat instalasi", envKey: "GIT_REPO", defaultValue: "", rules: { type: "string", required: false, regex: "^https://[A-Za-z0-9._/@:-]{3,200}$" }, userViewable: true, userEditable: false },
      { name: "Branch Git (opsional)", description: null, envKey: "GIT_BRANCH", defaultValue: "", rules: { type: "string", required: false, regex: "^[A-Za-z0-9._/-]{1,64}$" }, userViewable: true, userEditable: false },
    ],
  },
  {
    name: "Minecraft Java (Vanilla)",
    description: "Server Minecraft Java resmi dari Mojang. Versi bisa diatur lewat MC_VERSION.",
    dockerImage: "eclipse-temurin:21-jre",
    startup: "java -Xms128M -Xmx$((SERVER_MEMORY * 85 / 100))M -jar {{JARFILE}} --nogui --port {{SERVER_PORT}}",
    stopType: "COMMAND",
    stopValue: "stop",
    startupDoneRegex: "\\]: Done \\(",
    installImage: "alpine:3.20",
    installScript: [
      "set -e",
      "apk add --no-cache curl jq >/dev/null",
      "cd /mnt/server",
      "if [ \"$EULA\" != \"TRUE\" ]; then echo 'EULA harus TRUE untuk melanjutkan.'; exit 1; fi",
      "M=$(curl -fsSL https://piston-meta.mojang.com/mc/game/version_manifest_v2.json)",
      "V=\"$MC_VERSION\"",
      "if [ \"$V\" = \"latest\" ]; then V=$(echo \"$M\" | jq -r '.latest.release'); fi",
      "U=$(echo \"$M\" | jq -r --arg v \"$V\" '.versions[] | select(.id==$v) | .url')",
      "if [ -z \"$U\" ]; then echo \"Versi $V tidak ditemukan\"; exit 1; fi",
      "J=$(curl -fsSL \"$U\" | jq -r '.downloads.server.url')",
      "echo \"Mengunduh server Minecraft $V ...\"",
      "curl -fsSL -o \"$JARFILE\" \"$J\"",
      "echo 'eula=true' > eula.txt",
      "echo 'Instalasi selesai.'",
    ].join("\n"),
    fileDenylist: [],
    variables: [
      { name: "Versi Minecraft", description: "latest atau nomor versi, mis. 1.21.4", envKey: "MC_VERSION", defaultValue: "latest", rules: { type: "string", required: true, regex: "^(latest|[0-9]+\\.[0-9]+(\\.[0-9]+)?)$" }, userViewable: true, userEditable: false },
      { name: "File server", description: null, envKey: "JARFILE", defaultValue: "server.jar", rules: { type: "string", required: true, regex: "^[a-zA-Z0-9_.-]{1,64}$" }, userViewable: true, userEditable: false },
      { name: "Setujui EULA Minecraft", description: "TRUE berarti kamu menyetujui EULA Mojang", envKey: "EULA", defaultValue: "TRUE", rules: { type: "enum", required: true, options: ["TRUE", "FALSE"] }, userViewable: true, userEditable: false },
    ],
  },
];

try {
  if ((await prisma.location.count()) === 0) {
    await prisma.location.create({ data: { short: "id-1", description: "Indonesia (default)" } });
    console.log("[seed] lokasi default id-1 dibuat");
  }
  const nestFor = async (name) => {
    const nest = await prisma.nest.upsert({
      where: { name },
      update: {},
      create: { name, description: name === "Minecraft" ? "Server Minecraft" : "Bot dan aplikasi Node.js", author: "kenverse" },
    });
    return nest.id;
  };
  for (const { variables, ...egg } of eggs) {
    const nestId = await nestFor(egg.name.includes("Minecraft") ? "Minecraft" : "Bot WhatsApp");
    if (await prisma.egg.findUnique({ where: { name: egg.name } })) {
      await prisma.egg.updateMany({ where: { name: egg.name, nestId: null }, data: { nestId } });
      console.log(`[seed] egg "${egg.name}" sudah ada, dilewati`);
      continue;
    }
    await prisma.egg.create({ data: { ...egg, nestId, author: "kenverse", variables: { create: variables } } });
    console.log(`[seed] egg "${egg.name}" dibuat`);
  }
} finally {
  await prisma.$disconnect();
}
