import { EggForm } from "../egg-form";

export const metadata = { title: "Egg baru" };

export default function Page() {
  return <EggForm mode="create" />;
}
