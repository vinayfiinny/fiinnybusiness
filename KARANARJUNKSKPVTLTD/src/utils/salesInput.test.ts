import { describe, expect, it } from 'vitest';
import { MAX_EXPENSE, amountText, isAmountOk, isMobileOk, isShopNameOk, mobileDigits, personText, toAmount } from './salesInput';

describe('phone box', () => {
    it.each([
        ['98765 43210', '9876543210'], ['+91 98765-43210', '9876543210'], ['09876543210', '9876543210'],
        ['919876543210', '9876543210'], ['00919876543210', '9876543210'], ['98765432109', '9876543210'],
        ['abc', ''], ['98a76', '9876'], ['9198765432', '9198765432'], ['91987654321', '91987654321'],
    ])('%s becomes %s', (raw, want) => expect(mobileDigits(raw)).toBe(want));
    it('typing a number with its country code ends on the right number', () => {
        let box = '';
        for (const c of '919876543210') box = mobileDigits(box + c);
        expect(box).toBe('9876543210');
    });
    it('takes blank or a real 10-digit mobile only', () => {
        expect(['', ' ', '9876543210', '6000000001'].map(isMobileOk)).toEqual([true, true, true, true]);
        expect(['987654321', '98765432101', '5876543210', '0123456789', '9999999999', '98765abcde'].some(isMobileOk)).toBe(false);
    });
});

describe('amount box', () => {
    it.each([
        ['1,50,000', '150000'], ['₹ 2,500.50', '2500.50'], ['12.', '12.'], ['', ''],
        ['-500', 'was'], ['5e3', 'was'], ['12.345', 'was'], ['1.2.3', 'was'], ['12abc', 'was'], ['12345678901', 'was'],
    ])('%s becomes %s', (raw, want) => expect(amountText(raw, 'was')).toBe(want));
    it('knows blank, zero, too much and broken amounts', () => {
        expect([toAmount(''), toAmount('0'), toAmount('.'), toAmount('99.999')]).toEqual([null, null, null, 100]);
        expect([isAmountOk('', 10), isAmountOk('10', 10), isAmountOk('10.01', 10), isAmountOk('.', 10)]).toEqual([true, true, false, false]);
        expect(isAmountOk('1000001', MAX_EXPENSE)).toBe(false);
    });
});

it('names', () => {
    expect(['Om Agro', 'श्री कृषी', '3M'].every(isShopNameOk)).toBe(true);
    expect(['', ' a ', '123', '--'].some(isShopNameOk)).toBe(false);
    expect(personText('Ravi 98765')).toBe('Ravi ');
});
