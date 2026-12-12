import { ServerView } from "./server-view";

export const metadata = { title: "Server" };

export default function Page({ params }: { params: { id: string } }) {
  return <ServerView id={params.id} />;
}
