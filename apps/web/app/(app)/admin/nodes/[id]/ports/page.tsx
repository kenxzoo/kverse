import { PortsView } from "./ports-view";

export const metadata = { title: "Port node" };

export default function Page({ params }: { params: { id: string } }) {
  return <PortsView id={params.id} />;
}
