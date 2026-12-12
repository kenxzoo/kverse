import type { Metadata, Viewport } from "next";
import "./globals.css";
import { ToastProvider } from "@/components/ui/toast";

export const metadata: Metadata = {
  title: { default: "Kenverse Server Container", template: "%s · Kenverse" },
  description: "Kenverse Server Container — panel pengelolaan container server game dan bot.",
  applicationName: "Kenverse",
  appleWebApp: { capable: true, title: "Kenverse", statusBarStyle: "black-translucent" },
  icons: { icon: "/icon.svg" },
};
export const viewport: Viewport = { themeColor: "#090a0d", width: "device-width", initialScale: 1 };

const themeScript = `try{if(localStorage.getItem('kv-theme')==='light')document.documentElement.classList.remove('dark')}catch(e){}`;

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="id" className="dark" suppressHydrationWarning>
      <head>
        <link rel="preconnect" href="https://fonts.googleapis.com" />
        <link rel="preconnect" href="https://fonts.gstatic.com" crossOrigin="anonymous" />
        <link
          rel="stylesheet"
          href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&family=JetBrains+Mono:wght@400;500&family=Space+Grotesk:wght@500;600;700&display=swap"
        />
        <script dangerouslySetInnerHTML={{ __html: themeScript }} />
      </head>
      <body>
        <a href="#konten" className="sr-only focus:not-sr-only focus:fixed focus:left-3 focus:top-3 focus:z-[100] focus:rounded-lg focus:bg-neon-cyan focus:px-3 focus:py-2 focus:text-[#041014]">
          Lewati ke konten
        </a>
        <ToastProvider>{children}</ToastProvider>
      </body>
    </html>
  );
}
