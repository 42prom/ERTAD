import { useConsolePreferences } from "./useConsolePreferences";
import Input from "./ui/Input";

interface StepUpTotpFieldProps {
  id: string;
  value: string;
  onChange: (next: string) => void;
  disabled?: boolean;
  label?: string;
}

export function StepUpTotpField({
  id,
  value,
  onChange,
  disabled,
  label,
}: StepUpTotpFieldProps) {
  const { language } = useConsolePreferences();
  return (
    <Input
      id={id}
      type="text"
      inputMode="numeric"
      autoComplete="one-time-code"
      maxLength={16}
      placeholder="123456"
      label={
        label ??
        (language === "ka"
          ? "2FA / TOTP კოდი (თუ ჩართულია)"
          : "2FA / TOTP code (if enabled)")
      }
      value={value}
      onChange={(e) => onChange(e.target.value)}
      disabled={disabled}
    />
  );
}
