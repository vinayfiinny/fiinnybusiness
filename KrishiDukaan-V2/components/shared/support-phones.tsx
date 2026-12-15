const contacts = [
  { number: "+91 93071 99040", role: "primary" },
  { number: "+91 86580 32751", role: "secondary" },
] as const;

export default function SupportPhones({
  primary = "Primary",
  secondary = "Secondary",
  className = "",
}: {
  primary?: string;
  secondary?: string;
  className?: string;
}) {
  return (
    <span className={`flex flex-wrap gap-x-5 gap-y-1 ${className}`}>
      {contacts.map(({ number, role }) => (
        <a
          key={role}
          href={`tel:${number.replaceAll(" ", "")}`}
          className="inline-flex flex-wrap items-baseline gap-x-2 py-1 hover:underline"
        >
          <span className="text-xs font-medium opacity-90">
            {role === "primary" ? primary : secondary}
          </span>
          <span className="whitespace-nowrap font-bold">{number}</span>
        </a>
      ))}
    </span>
  );
}
