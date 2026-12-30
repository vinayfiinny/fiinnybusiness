import { useTranslation } from 'react-i18next';
import { fmtINR } from '../../utils/gstCalculator';
import { amountText, isAmountOk, isMobileOk, mobileDigits } from '../../utils/salesInput';

interface FieldProps {
    label: string;
    value: string;
    onChange: (v: string) => void;
}

/** A 10-digit Indian mobile. Only digits can be typed; +91 is removed. */
export function PhoneField({ label, value, onChange }: FieldProps) {
    const { t } = useTranslation();
    const ok = isMobileOk(value);
    return (
        <label className="fs-field">
            <span>{label}</span>
            <input className="fs-input" type="tel" inputMode="numeric" autoComplete="off" value={value}
                aria-invalid={!ok} onChange={e => onChange(mobileDigits(e.target.value))} />
            {!ok && <span className="fs-field-error">{t('fieldSales.check.phone')}</span>}
        </label>
    );
}

/** Rupees with up to two decimals; letters and minus signs cannot be typed. */
export function AmountField({ label, value, onChange, max, required = false }: FieldProps & { max: number; required?: boolean }) {
    const { t } = useTranslation();
    const ok = isAmountOk(value, max);
    return (
        <label className="fs-field">
            <span>{label}{required && ' *'}</span>
            <input className="fs-input" inputMode="decimal" autoComplete="off" placeholder="0" required={required} value={value}
                aria-invalid={!ok} onChange={e => onChange(amountText(e.target.value, value))} />
            {!ok && <span className="fs-field-error">{t('fieldSales.check.amount', { max: fmtINR(max) })}</span>}
        </label>
    );
}
