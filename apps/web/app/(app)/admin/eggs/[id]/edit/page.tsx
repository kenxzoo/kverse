import { EggForm } from "../../egg-form";

export const metadata = { title: "Edit egg" };

export default function Page({ params }: { params: { id: string } }) {
  return <EggForm mode="edit" id={params.id} />;
}
