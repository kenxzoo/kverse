import { NodeForm } from "../node-form";

export const metadata = { title: "Node baru" };

export default function Page() {
  return <NodeForm mode="create" />;
}
