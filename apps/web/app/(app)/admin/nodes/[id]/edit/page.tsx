import { NodeForm } from "../../node-form";

export const metadata = { title: "Edit node" };

export default function Page({ params }: { params: { id: string } }) {
  return <NodeForm mode="edit" id={params.id} />;
}
