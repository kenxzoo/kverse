import { NodeInstallView } from "./install-view";

export const metadata = { title: "Perintah pasang node" };

export default function Page({ params }: { params: { id: string } }) {
  return <NodeInstallView id={params.id} />;
}
