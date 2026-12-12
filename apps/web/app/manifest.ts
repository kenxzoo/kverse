import type { MetadataRoute } from "next";

export default function manifest(): MetadataRoute.Manifest {
  return {
    name: "Kenverse Server Container",
    short_name: "Kenverse",
    description: "Panel pengelolaan container server game dan bot.",
    start_url: "/dashboard",
    display: "standalone",
    background_color: "#090a0d",
    theme_color: "#090a0d",
    icons: [{ src: "/icon.svg", sizes: "any", type: "image/svg+xml" }],
  };
}
