require('dotenv').config();
const express = require('express');
const cron = require('node-cron');
const cors = require('cors');
const multer = require('multer');
const fetch = require('node-fetch');
const mongoose = require('mongoose');
const admin = require('firebase-admin');
const {
    startOfWeek, endOfWeek, subWeeks, format,
    subMonths, subYears, startOfMonth, endOfMonth,
    startOfYear, endOfYear, addDays, addWeeks, addMonths, getYear, getMonth, addYears
} = require('date-fns');

const app = express();


// --- Middleware ---
app.use(cors());
app.use(express.json());
const upload = multer({ storage: multer.memoryStorage() });

// --- Authentication Middleware ---
const authMiddleware = async (req, res, next) => {
    const { authorization } = req.headers;
    if (!authorization || !authorization.startsWith('Bearer ')) {
        return res.status(401).send('Unauthorized: No token provided.');
    }
    const idToken = authorization.split('Bearer ')[1];
    try {
        const decodedToken = await admin.auth().verifyIdToken(idToken);
        req.user = decodedToken;
        next();
    } catch (error) {
        res.status(401).send('Unauthorized: Invalid token.');
    }
};

const expenseSchema = new mongoose.Schema({
    userId: { type: String, required: true, index: true },
    description: { type: String, required: true },
    amount: { type: Number, required: true },
    tags: { type: [String], default: ['General'] },
    expenseDate: { type: Date, default: Date.now },
    linkedInvoiceId: { type: String, required: false, index: true }
});

const Expense = mongoose.model('Expense', expenseSchema);

const userSchema = new mongoose.Schema({
    uid: { type: String, required: true, unique: true },
    email: { type: String, unique: true, sparse: true },
    fcmToken: { type: String, required: false },
    monthlyBudget: { type: Number, default: 0 }
});
const User = mongoose.model('User', userSchema, 'kuberai_users');

// --- Mongoose Schema & Model ---
const invoiceSchema = new mongoose.Schema({
    userId: { type: String, required: true, index: true },
    vendor: { type: String, required: true },
    amount: { type: Number, required: true },
    dueDate: { type: Date, required: false, default: null },
    isPaid: { type: Boolean, default: false },
    paidAt: { type: Date, default: null },
    category: { type: String, default: 'Other' },
    isRecurring: { type: Boolean, default: false },
    recurrenceInterval: { type: String, default: null },
    createdAt: { type: Date, default: Date.now },
    dealFinderAttempts: { type: Number, default: 3 }
});

const analysisCache = new Map();

function setCache(userId, analysis, count, total) {
    analysisCache.set(userId, {
        data: analysis,
        lastExpenseCount: count,
        lastExpenseTotal: total,
        lastUpdatedAt: new Date()
    });
}

function getCache(userId) {
    return analysisCache.get(userId);
}

const Invoice = mongoose.model('Invoice', invoiceSchema);

async function callGeminiAPI(fileBuffer, mimeType) {
    const apiKey = process.env.GEMINI_API_KEY;
    const url = `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-05-20:generateContent?key=${apiKey}`;
    const prompt = `Analyze this document. Extract: "vendor", "amount", "dueDate" (YYYY-MM-DD, null if not found), "category". Return as minified JSON.`;
    const payload = {
        contents: [{ parts: [{ text: prompt }, { inline_data: { mime_type: mimeType, data: fileBuffer.toString('base64') } }] }],
        generationConfig: { "response_mime_type": "application/json" }
    };
    console.log(`Sending to Gemini. MimeType: ${mimeType}, Base64 data length: ${fileBuffer.toString('base64').length}`);
    try {
        const response = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
        if (!response.ok) throw new Error(`API call failed with status: ${response.status}`);
        const result = await response.json();
        return JSON.parse(result.candidates[0].content.parts[0].text);
    } catch (error) {
        return null;
    }
};

async function generateAnalysis(expenses, userName, budget) {
    const apiKey = process.env.GEMINI_API_KEY;
    const url = `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-05-20:generateContent?key=${apiKey}`;
    const prompt = `
        Act as a friendly, encouraging financial coach named 'Fin'.
        The user's name is ${userName || 'there'}. Their monthly budget is ₹${budget}.
        Here is a JSON array of their spending over the last 30 days:
        ${JSON.stringify(expenses)}

        Your task is to provide a short, conversational summary (2-3 paragraphs).
        1. Start by addressing ${userName || 'them'} directly. Keep the font simple and refrain using bold or italics in the message text.
        2. Mention their total spending and compare it to their budget. Are they on track? If not suggest methods and hacks to save more.
        3. Identify their top spending category.
        4. Find one simple, actionable insight related to their budget.
        5. End with a positive, forward-looking thought.
        IMPORTANT: Use gender-neutral pronouns (they/them).
    `;

    const payload = { contents: [{ parts: [{ text: prompt }] }] };

    try {
        const response = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
        if (!response.ok) throw new Error(`API call failed: ${response.status}`);
        const result = await response.json();
        return result.candidates[0].content.parts[0].text;
    } catch (error) {
        console.error("Error generating analysis:", error);
        return "I'm having a little trouble analyzing the data right now. Please try again in a moment.";
    }
}

async function findBetterDeals(vendor, amount, category) {
    const apiKey = process.env.GEMINI_API_KEY;
    const url = `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-05-20:generateContent?key=${apiKey}`;

    const prompt = `
        Act as a helpful financial assistant in India. The user is currently paying ₹${amount} on ${category} for a service from "${vendor}".
        Search for better deals for this service.
    `;

    const payload = { contents: [{ parts: [{ text: prompt }] }], tools: [{ "google_search": {} }] };

    try {
        const response = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
        if (!response.ok) throw new Error(`API call failed: ${response.status}`);
        const result = await response.json();
        return result.candidates[0].content.parts[0].text;
    } catch (error) {
        console.error("Error finding deals:", error);
        return "Sorry, I couldn't search for deals at the moment. Please try again later.";
    }
}

app.use('/api', authMiddleware);

app.get('/api/analysis', async (req, res) => {
    try {
        const thirtyDaysAgo = new Date(new Date().setDate(new Date().getDate() - 30));
        const [recentExpenses, user] = await Promise.all([
            Expense.find({ userId: req.user.uid, expenseDate: { $gte: thirtyDaysAgo } }),
            User.findOne({ uid: req.user.uid })
        ]);
        const cache = getCache(req.user.uid);

        const currentExpenseCount = recentExpenses.length;
        const currentTotalAmount = recentExpenses.reduce((sum, exp) => sum + exp.amount, 0);
        const budget = user ? user.monthlyBudget : 0;
        if (cache &&
            cache.lastExpenseCount === currentExpenseCount &&
            cache.lastExpenseTotal === currentTotalAmount
        ) {
            return res.json({ cached: true, analysis: cache.data });
        }

        const analysisText = await generateAnalysis(recentExpenses, req.user.name, budget);
        setCache(req.user.uid, analysisText, currentExpenseCount, currentTotalAmount);
        res.json({ cached: false, analysis: analysisText });

    } catch (error) {
        res.status(500).json({ status: 'error', message: 'Failed to generate analysis.' });
    }
});

app.get('/api/user/budget', async (req, res) => {
    try {
        const user = await User.findOne({ uid: req.user.uid });
        const now = new Date();
        const year = getYear(now);
        const month = getMonth(now) + 1;

        // Use a timezone-aware aggregation to get the correct total
        const expensesResult = await Expense.aggregate([
            {
                $match: {
                    userId: req.user.uid,
                    $expr: {
                        $and: [
                            { $eq: [{ $year: { date: "$expenseDate", timezone: "Asia/Kolkata" } }, year] },
                            { $eq: [{ $month: { date: "$expenseDate", timezone: "Asia/Kolkata" } }, month] }
                        ]
                    }
                }
            },
            { $group: { _id: null, total: { $sum: "$amount" } } }
        ]);

        const totalExpenses = expensesResult.length > 0 ? expensesResult[0].total : 0;

        res.json({
            monthlyBudget: user ? user.monthlyBudget : 0,
            totalExpenses: totalExpenses
        });
    } catch (error) {
        console.error("Error fetching budget data:", error);
        res.status(500).json({ error: 'Failed to fetch budget data.' });
    }
});

app.put('/api/user/budget', async (req, res) => {
    try {
        const { monthlyBudget } = req.body;
        await User.findOneAndUpdate(
            { uid: req.user.uid },
            { $set: { monthlyBudget } },
            { new: true, upsert: true }
        );
        res.json({ status: 'success', message: "Budget updated" });
    } catch (error) {
        console.error("Error in PUT /api/user/budget:", error);
        res.status(500).json({ error: 'Failed to update budget.' });
    }
});

app.get('/api/invoices', async (req, res) => {
    try {
        const { sortBy = 'createdAt', order = 'desc', search = '' } = req.query;

        // Build the search query
        const query = { userId: req.user.uid };
        if (search) {
            // Case-insensitive search on the vendor field
            query.vendor = { $regex: search, $options: 'i' };
        }

        // Build the sort options
        const sortOptions = { [sortBy]: order === 'asc' ? 1 : -1 };

        const invoices = await Invoice.find(query).sort(sortOptions);
        res.json(invoices);

    } catch (error) {
        res.status(500).json({ status: 'error', message: 'Failed to fetch invoices.' });
    }
});

app.post('/api/invoices', async (req, res) => {
    try {
        if (!req.body.amount || parseFloat(req.body.amount) <= 0) {
            return res.status(400).json({ status: 'error', message: 'A positive amount is required.' });
        }
        const invoiceData = { ...req.body, userId: req.user.uid };
        const newInvoice = new Invoice(invoiceData);
        await newInvoice.save();
        res.status(201).json({ status: 'success', data: newInvoice });
    } catch (error) {
        res.status(500).json({ status: 'error', message: 'Failed to save invoice.' });
    }
});

app.post('/api/upload', upload.single('invoice'), async (req, res) => {
    if (!req.file) return res.status(400).json({ message: 'No file uploaded.' });
    console.log('File received in memory:', {
        originalname: req.file.originalname,
        mimetype: req.file.mimetype,
        size: req.file.size
    });
    try {
        const resultData = await callGeminiAPI(req.file.buffer, req.file.mimetype);
        if (resultData && resultData.vendor && resultData.amount && parseFloat(resultData.amount) > 0) {
            const invoiceData = { ...resultData, userId: req.user.uid };
            const newInvoice = new Invoice(invoiceData);
            await newInvoice.save();
            res.status(201).json({ status: 'success', data: newInvoice });
        } else {
            res.json({ status: 'manual_required', partialData: resultData || {} });
        }
    } catch (error) {
        res.status(500).json({ status: 'error', message: 'An unexpected error occurred.' });
    }
});

app.put('/api/invoices/:id', async (req, res) => {
    try {
        if (!req.body.amount || parseFloat(req.body.amount) <= 0) {
            return res.status(400).json({ status: 'error', message: 'A positive amount is required.' });
        }
        const { id } = req.params;
        const updatedInvoice = await Invoice.findOneAndUpdate(
            { _id: id, userId: req.user.uid },
            req.body,
            { new: true }
        );
        if (!updatedInvoice) {
            return res.status(404).json({ status: 'error', message: 'Invoice not found or user not authorized.' });
        }
        res.json({ status: 'success', data: updatedInvoice });
    } catch (error) {
        res.status(500).json({ status: 'error', message: 'Failed to update invoice.' });
    }
});

app.delete('/api/invoices/:id', async (req, res) => {
    try {
        const { id } = req.params;
        const result = await Invoice.findOneAndDelete({ _id: id, userId: req.user.uid });

        if (!result) {
            return res.status(404).json({ status: 'error', message: 'Invoice not found or user not authorized.' });
        }
        res.json({ status: 'success', message: 'Invoice deleted successfully.' });
    } catch (error) {
        res.status(500).json({ status: 'error', message: 'Failed to delete invoice.' });
    }
});

app.post('/api/find-deals', async (req, res) => {
    try {
        const { invoiceId, vendor, amount } = req.body;
        if (!invoiceId || !vendor || !amount) {
            return res.status(400).json({ error: 'Invoice ID, vendor, and amount are required.' });
        }

        const invoice = await Invoice.findOne({ _id: invoiceId, userId: req.user.uid });
        if (!invoice) {
            return res.status(404).json({ error: 'Invoice not found.' });
        }

        const attemptsLeft = invoice.dealFinderAttempts ?? 3;

        if (attemptsLeft <= 0) {
            let errorMessage = 'You have no deal finder attempts left for this billing cycle.';

            // Check if a due date exists to add to the message
            if (invoice.dueDate) {
                const nextCycleDate = format(new Date(invoice.dueDate), 'MMMM d, yyyy');
                errorMessage += ` Your next cycle begins after ${nextCycleDate}.`;
            }

            return res.status(429).json({ error: errorMessage });
        }

        invoice.dealFinderAttempts = attemptsLeft - 1;
        await invoice.save();

        const dealText = await findBetterDeals(vendor, amount, invoice.category);
        res.json({ deal: dealText, updatedInvoice: invoice });
    } catch (error) {
        res.status(500).json({ error: 'Failed to find deals.' });
    }
});

app.patch('/api/invoices/:id/set-recurring', async (req, res) => {
    try {
        const { id } = req.params;
        const { interval } = req.body;

        const invoice = await Invoice.findOne({ _id: id, userId: req.user.uid });
        if (!invoice) return res.status(404).json({ status: 'error', message: 'Invoice not found.' });

        if (interval) {
            if (!invoice.dueDate) return res.status(400).json({ status: 'error', message: 'Cannot set recurrence on an invoice with no due date.' });

            invoice.isRecurring = true;
            invoice.recurrenceInterval = interval;

            // This logic is now handled by the cron job, so we just set the flag.
            // You could optionally calculate the first future date here as well.

        } else {
            invoice.isRecurring = false;
            invoice.recurrenceInterval = null;
        }

        await invoice.save();
        res.json({ status: 'success', data: invoice });
    } catch (error) {
        res.status(500).json({ status: 'error', message: 'Failed to update invoice.' });
    }
});


app.get('/api/chart-data', async (req, res) => {
    try {
        const { range = 'week', offset = 0 } = req.query;
        const offsetNum = parseInt(offset, 10);
        const today = new Date();
        let start, end, groupBy, labels, data;
        let matchExpression;

        switch (range) {
            case 'month': {
                const targetMonth = subMonths(today, offsetNum);
                start = startOfMonth(targetMonth);
                end = endOfMonth(targetMonth);
                groupBy = { $dayOfMonth: { date: "$expenseDate", timezone: "Asia/Kolkata" } };
                const totalDays = end.getDate();
                data = new Array(totalDays).fill(0);

                // Labels only for multiples of 5 + last day
                labels = Array.from({ length: totalDays }, (_, i) => {
                    const day = i + 1;
                    if (day % 5 === 0 || day === totalDays) return day.toString();
                    return '';
                });
                const year = getYear(targetMonth);
                const month = getMonth(targetMonth) + 1;
                matchExpression = {
                    $and: [
                        { $eq: [{ $year: { date: "$expenseDate", timezone: "Asia/Kolkata" } }, year] },
                        { $eq: [{ $month: { date: "$expenseDate", timezone: "Asia/Kolkata" } }, month] }
                    ]
                };

                break;
            }
            case 'year': {
                const targetYear = today.getFullYear() - offsetNum;
                start = startOfYear(new Date(targetYear, 0, 1));
                end = endOfYear(new Date(targetYear, 11, 31));
                groupBy = { $month: { date: "$expenseDate", timezone: "Asia/Kolkata" } };
                data = new Array(12).fill(0);
                labels = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

                matchExpression = {
                    $and: [
                        { $gte: ["$expenseDate", start] },
                        { $lte: ["$expenseDate", end] }
                    ]
                };
                break;
            }
            case 'week':
            default: {
                const targetWeek = subWeeks(today, offsetNum);
                start = startOfWeek(targetWeek, { weekStartsOn: 0 });
                end = endOfWeek(targetWeek, { weekStartsOn: 0 });
                groupBy = { $dayOfWeek: { date: "$expenseDate", timezone: "Asia/Kolkata" } };
                data = new Array(7).fill(0);
                labels = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

                matchExpression = {
                    $and: [
                        { $gte: ["$expenseDate", start] },
                        { $lte: ["$expenseDate", end] }
                    ]
                };
                break;
            }
        }

        const aggregation = await Expense.aggregate([
            {
                $match: {
                    userId: req.user.uid,
                    $expr: matchExpression // Use the dynamically built expression
                }
            },
            { $group: { _id: groupBy, totalAmount: { $sum: "$amount" } } },
            { $sort: { _id: 1 } }
        ]);

        let total = 0;
        aggregation.forEach(item => {
            let index = item._id - 1;
            if (index >= 0 && index < data.length) {
                data[index] = item.totalAmount;
                total += item.totalAmount;
            }
        });

        const dateRange = `${format(start, 'MMM d, yyyy')} - ${format(end, 'MMM d, yyyy')}`;
        res.json({ chartData: { labels, datasets: [{ data }] }, total, dateRange });

    } catch (error) {
        console.error("Error fetching chart data:", error);
        res.status(500).json({ status: 'error', message: 'Failed to fetch chart data.' });
    }
});

async function updateRecurringInvoices() {
    const today = new Date();
    today.setHours(0, 0, 0, 0);

    const dueInvoices = await Invoice.find({
        isRecurring: true,
        dueDate: { $lte: today }
    });

    console.log(`[Recurring Job] Found ${dueInvoices.length} invoices to update.`);

    for (const invoice of dueInvoices) {
        console.log(`[Recurring Job] Updating invoice: ${invoice._id} for vendor ${invoice.vendor}`);

        const newExpense = new Expense({
            userId: invoice.userId,
            description: `Recurring payment: ${invoice.vendor}`,
            amount: invoice.amount,
            // We use the invoice's category and make it lowercase, wrapped in an array
            tags: [invoice.category.toLowerCase() || 'general'],
            expenseDate: new Date(), // Log the expense for today's date
            linkedInvoiceId: invoice._id.toString()
        });
        await newExpense.save();
        console.log(`[Recurring Job] Created expense entry for invoice ${invoice._id}`);

        let nextDueDate = new Date(invoice.dueDate);
        const [value, unit] = invoice.recurrenceInterval.split('-');
        const numValue = parseInt(value, 10);
        const addInterval = (date) => {
            switch (unit) {
                case 'week': return addWeeks(date, numValue);
                case 'month': return addMonths(date, numValue);
                case 'year': return addYears(date, numValue);
                default: return date;
            }
        };

        // Keep adding the interval until the due date is in the future
        while (nextDueDate <= today) {
            nextDueDate = addInterval(nextDueDate);
        }

        invoice.dueDate = nextDueDate;
        invoice.isPaid = false; 
        invoice.paidAt = null;
        await invoice.save();

        await sendNotificationToUser(
            invoice.userId,
            "Recurring Bill Updated",
            `Your bill for ${invoice.vendor} has a new due date: ${format(nextDueDate, 'MMM d, yyyy')}.`
        );
    }
}

async function sendNotificationToUser(userId, title, body, data = {}) {
    try {
        const user = await User.findOne({ uid: userId });
        if (!user || !user.fcmToken) {
            console.log(`[Push Notification] No FCM token for user ${userId}. Skipping.`);
            return;
        }

        // The fcmToken we have is an Expo Push Token
        const expoPushToken = user.fcmToken;

        const message = {
            to: expoPushToken,
            sound: 'default',
            title: title,
            body: body,
            data: data,
        };

        await fetch('https://exp.host/--/api/v2/push/send', {
            method: 'POST',
            headers: {
                'Accept': 'application/json',
                'Accept-encoding': 'gzip, deflate',
                'Content-Type': 'application/json',
            },
            body: JSON.stringify(message),
        });

        console.log(`✅ Push notification sent to Expo for user ${userId}`);
    } catch (err) {
        console.error("❌ Error sending push notification via Expo:", err);
    }
}

app.post('/api/save-token', async (req, res) => {
    try {
        const { fcmToken } = req.body;
        if (!fcmToken) return res.status(400).json({ message: "FCM token required" });
        await User.findOneAndUpdate(
            { uid: req.user.uid },
            { $set: { fcmToken } },
            { upsert: true }
        );
        res.json({ status: "success", message: "Token saved" });
    } catch (err) {
        console.error("Error in PUT /api/save-token:", err);
        res.status(500).json({ status: "error", message: "Failed to save token" });
    }
});

app.patch('/api/invoices/:id/toggle-paid', async (req, res) => {
    try {
        const { id } = req.params;
        const invoice = await Invoice.findOne({ _id: id, userId: req.user.uid });

        if (!invoice) {
            return res.status(404).json({ status: 'error', message: 'Invoice not found.' });
        }

        const isNowPaying = !invoice.isPaid;
        invoice.isPaid = isNowPaying;
        invoice.paidAt = isNowPaying ? new Date() : null;

        if (isNowPaying) {
            const newExpense = new Expense({
                userId: req.user.uid,
                description: `Payment for: ${invoice.vendor}`,
                amount: invoice.amount,
                tags: [invoice.category || 'General'],
                expenseDate: new Date(),
                linkedInvoiceId: invoice._id.toString()
            });
            await newExpense.save();
            console.log(`[Ledger] Created expense entry for invoice ${invoice._id}`);

        } else {
            const deletedExpense = await Expense.findOneAndDelete({
                userId: req.user.uid,
                linkedInvoiceId: invoice._id.toString()
            });
            if (deletedExpense) {
                console.log(`[Ledger] Deleted expense entry for invoice ${invoice._id}`);
            }
        }

        await invoice.save();
        res.json({ status: 'success', data: invoice });

    } catch (error) {
        console.error("Error toggling paid status:", error);
        res.status(500).json({ status: 'error', message: 'Failed to update invoice.' });
    }
});

app.post('/api/invoices/:id/advance-cycle', async (req, res) => {
    try {
        const { id } = req.params;
        const invoice = await Invoice.findOne({ _id: id, userId: req.user.uid });

        if (!invoice || !invoice.isRecurring) {
            return res.status(400).json({ message: 'Invoice not found or is not recurring.' });
        }

        // Calculate the next due date
        let nextDueDate = new Date(invoice.dueDate);
        const [value, unit] = invoice.recurrenceInterval.split('-');
        const numValue = parseInt(value, 10);

        switch (unit) {
            case 'week': nextDueDate = addWeeks(nextDueDate, numValue); break;
            case 'month': nextDueDate = addMonths(nextDueDate, numValue); break;
            case 'year': nextDueDate = addYears(nextDueDate, numValue); break;
        }

        // Reset the invoice for the next cycle
        invoice.dueDate = nextDueDate;
        invoice.isPaid = false;
        invoice.paidAt = null;

        invoice.dealFinderAttempts = 3;

        await invoice.save();
        res.json({ status: 'success', data: invoice });

    } catch (error) {
        res.status(500).json({ status: 'error', message: 'Failed to advance recurring invoice.' });
    }
});

app.get('/api/expenses', async (req, res) => {
    try {

        const matchConditions = [{ userId: req.user.uid }];
        const { page = 1, limit = 20, sortBy = 'expenseDate', order = 'desc', search = '', year, month, tags } = req.query;

        // --- Build the master filter stage ---
        if (search) {
            matchConditions.push({ description: { $regex: search, $options: 'i' } });
        }
        if (tags) {
            const tagsArray = tags.split(',').map(tag => tag.toLowerCase());
            matchConditions.push({ tags: { $in: tagsArray } });
        }
        if (year && month) {
            matchConditions.push({
                $expr: {
                    $and: [
                        { $eq: [{ $year: { date: "$expenseDate", timezone: "Asia/Kolkata" } }, parseInt(year)] },
                        { $eq: [{ $month: { date: "$expenseDate", timezone: "Asia/Kolkata" } }, parseInt(month)] }
                    ]
                }
            });
        }

        const matchStage = { $and: matchConditions };
        const pipeline = [{ $match: matchStage }];
        const skip = (parseInt(page) - 1) * parseInt(limit);

        // --- Run all queries concurrently using the single correct pipeline ---
        const [totalCountResult, expenses, summaryResult] = await Promise.all([
            Expense.aggregate([...pipeline, { $count: "total" }]),
            Expense.aggregate([...pipeline, { $sort: { [sortBy]: order === 'asc' ? 1 : -1 } }, { $skip: skip }, { $limit: parseInt(limit) }]),
            Expense.aggregate([...pipeline, { $group: { _id: null, totalAmount: { $sum: "$amount" }, totalCount: { $sum: 1 } } }])
        ]);

        const totalCount = totalCountResult.length > 0 ? totalCountResult[0].total : 0;
        const summary = summaryResult.length > 0 ? summaryResult[0] : null;

        res.json({
            expenses,
            totalPages: Math.ceil(totalCount / parseInt(limit)),
            currentPage: parseInt(page),
            summary: summary
        });

    } catch (error) {
        console.error("Error in GET /api/expenses:", error);
        res.status(500).json({ status: 'error', message: 'Failed to fetch expenses.' });
    }
});

app.post('/api/expenses', async (req, res) => {
    try {
        const { description, amount, tags, expenseDate } = req.body; // <-- Use 'tags', not 'category'
        if (!description || !amount) {
            return res.status(400).json({ message: 'Description and amount are required.' });
        }
        if (parseFloat(amount) <= 0) {
            return res.status(400).json({ message: 'Amount must be a positive number.' });
        }

        // 1. Define processedTags FIRST
        const processedTags = tags.split(',')
            .map(tag => tag.trim().toLowerCase())
            .filter(tag => tag);

        // 2. NOW build the expenseData object
        const expenseData = {
            userId: req.user.uid,
            description,
            amount: parseFloat(amount),
            tags: processedTags.length > 0 ? processedTags : ['general'], // <-- Use it here
            ...(expenseDate && { expenseDate: new Date(expenseDate) })
        };

        const newExpense = new Expense(expenseData);
        await newExpense.save();
        res.status(201).json({ status: 'success', data: newExpense });
    } catch (error) {
        res.status(500).json({ status: 'error', message: 'Failed to save expense.' });
    }
});

app.delete('/api/expenses/:id', async (req, res) => {
    try {
        const { id } = req.params;
        const expense = await Expense.findOne({ _id: id, userId: req.user.uid });

        if (!expense) {
            return res.status(404).json({ message: 'Expense not found or user not authorized.' });
        }

        if (expense.linkedInvoiceId) {
            // If it exists, find the original invoice and mark it as unpaid
            await Invoice.findOneAndUpdate(
                { _id: expense.linkedInvoiceId, userId: req.user.uid },
                { isPaid: false, paidAt: null }
            );
            console.log(`[Ledger Sync] Reverted paid status for invoice ${expense.linkedInvoiceId}`);
        }

        await Expense.findByIdAndDelete(id);

        res.json({ status: 'success', message: 'Expense deleted successfully.' });
    } catch (error) {
        res.status(500).json({ status: 'error', message: 'Failed to delete expense.' });
    }
});

app.put('/api/expenses/:id', async (req, res) => {
    try {
        const { id } = req.params;
        const { description, amount, tags, expenseDate } = req.body;

        if (!description || !amount) {
            return res.status(400).json({ message: 'Description and amount are required.' });
        }
        if (parseFloat(amount) <= 0) {
            return res.status(400).json({ message: 'Amount must be a positive number.' });
        }

        const updatedData = {
            description,
            amount: parseFloat(amount),
        };

        if (tags && Array.isArray(tags)) {
            const processedTags = tags
                .map(tag => String(tag).trim().toLowerCase())
                .filter(tag => tag);

            updatedData.tags = processedTags.length > 0 ? processedTags : ['general'];
        }

        if (expenseDate && !isNaN(new Date(expenseDate).getTime())) {
            updatedData.expenseDate = new Date(expenseDate);
        }

        const updatedExpense = await Expense.findOneAndUpdate(
            { _id: id, userId: req.user.uid },
            { $set: updatedData },
            { new: true }
        );

        if (!updatedExpense) {
            return res.status(404).json({ message: 'Expense not found or user not authorized.' });
        }
        res.json({ status: 'success', data: updatedExpense });

    } catch (error) {
        console.error("Error in PUT /api/expenses/:id:", error);
        res.status(500).json({ status: 'error', message: 'Failed to update expense.' });
    }
});

app.get('/api/expenses/overview', async (req, res) => {
    try {
        const overview = await Expense.aggregate([
            // Stage 1: Match only documents where expenseDate is a valid BSON date type.
            {
                $match: {
                    userId: req.user.uid,
                    expenseDate: { $exists: true, $ne: null, $type: 9 }
                }
            },

            // Stage 2: Safely project the year and month with the correct timezone.
            {
                $project: {
                    year: { $year: { date: "$expenseDate", timezone: "Asia/Kolkata" } },
                    month: { $month: { date: "$expenseDate", timezone: "Asia/Kolkata" } }
                }
            },

            // --- THE CRITICAL FIX IS HERE ---
            // Stage 3: Immediately filter out any results where the projection failed and returned null.
            {
                $match: {
                    year: { $ne: null },
                    month: { $ne: null }
                }
            },

            // Stage 4: Group by year to collect the unique months from the clean data.
            {
                $group: {
                    _id: "$year",
                    months: { $addToSet: "$month" }
                }
            },

            // Stage 5: Sort the years.
            { $sort: { _id: -1 } }
        ]);

        // Format the data correctly for the frontend.
        const formattedOverview = overview.map(item => {
            item.months.sort((a, b) => b - a);
            return {
                year: item._id,
                months: item.months
            };
        });

        res.json(formattedOverview);
    } catch (error) {
        console.error("Error fetching expense overview:", error);
        res.status(500).json({ status: 'error', message: 'Failed to fetch expense overview.' });
    }
});

app.post('/api/expenses/bulk', async (req, res) => {
    try {
        const { items, expenseDate } = req.body;

        if (!items || !Array.isArray(items) || items.length === 0 || !expenseDate) {
            return res.status(400).json({ message: 'A valid date and an array of items are required.' });
        }

        // 1. Filter and map through the incoming items in one step
        const documentsToInsert = items
            .filter(item => item.description && item.amount && !isNaN(parseFloat(item.amount)) && parseFloat(item.amount) > 0)
            .map(item => {
                // 'item.tags' is now an ARRAY sent from the frontend.
                // We just need to ensure the tags in the array are cleaned and lowercased.
                const processedTags = item.tags
                    .map(tag => String(tag).trim().toLowerCase())
                    .filter(tag => tag);

                // 3. Return a single, complete object for this item
                return {
                    userId: req.user.uid,
                    description: item.description,
                    amount: parseFloat(item.amount),
                    tags: processedTags.length > 0 ? processedTags : ['general'],
                    expenseDate: new Date(expenseDate)
                };
            });

        if (documentsToInsert.length === 0) {
            return res.status(400).json({ message: 'No valid items to insert.' });
        }

        // 4. Use insertMany with the final array of processed documents
        const newExpenses = await Expense.insertMany(documentsToInsert);

        res.status(201).json({ status: 'success', data: newExpenses });

    } catch (error) {
        console.error("Error in /api/expenses/bulk:", error);
        res.status(500).json({ status: 'error', message: 'Failed to save expenses.' });
    }
});

app.get('/api/tags/top', async (req, res) => {
    try {
        console.log(`[Top Tags] Received request from user: ${req.user.uid}`);
        const topTags = await Expense.aggregate([
            // Stage 1: Match documents for the logged-in user
            { $match: { userId: req.user.uid } },

            { $unwind: '$tags' },
            {
                $group: {
                    _id: '$tags',
                    count: { $sum: 1 }
                }
            },
            { $sort: { count: -1 } },
            { $limit: 5 },
            {
                $project: {
                    _id: 0,
                    tag: '$_id'
                }
            }
        ]);
        console.log(`[Top Tags] Aggregation result count: ${topTags.length}`);
        const tagsArray = topTags.map(item => item.tag);
        console.log(`[Top Tags] Sending successful response:`, JSON.stringify(tagsArray));
        res.json(tagsArray);

    } catch (error) {
        console.error("Error fetching top tags:", error);
        res.status(500).json({ status: 'error', message: 'Failed to fetch top tags.' });
    }
});

app.get('/api/tags/all', async (req, res) => {
    try {
        const allTags = await Expense.aggregate([
            { $match: { userId: req.user.uid } },
            { $unwind: '$tags' },
            {
                $group: {
                    _id: { $toLower: '$tags' },
                    count: { $sum: 1 }
                }
            },
            { $sort: { count: -1 } },
            { $project: { _id: 0, tag: '$_id' } }
        ]);

        const tagsArray = allTags.map(item => item.tag);
        const capitalizedTags = tagsArray.map(tag => tag.charAt(0).toUpperCase() + tag.slice(1));
        res.json(capitalizedTags);

    } catch (error) {
        console.error("Error fetching all tags:", error);
        res.status(500).json({ status: 'error', message: 'Failed to fetch all tags.' });
    }
});

app.delete('/api/tags/:tagName', async (req, res) => {
    try {
        // We use decodeURIComponent to handle tags with special characters like spaces
        const tagName = decodeURIComponent(req.params.tagName);

        if (!tagName) {
            return res.status(400).json({ status: 'error', message: 'Tag name is required.' });
        }

        // We will always operate on the lowercase version of the tag
        const tagToDelete = tagName.toLowerCase();

        const result = await Expense.updateMany(
            // Filter: Find all expenses for this user that contain the tag
            { userId: req.user.uid, tags: tagToDelete },
            // Update: Use $pull to remove the specific tag from the 'tags' array
            { $pull: { tags: tagToDelete } }
        );

        if (result.modifiedCount === 0) {
            return res.status(404).json({ status: 'success', message: `Tag '${tagName}' not found in any expenses.` });
        }

        res.json({
            status: 'success',
            message: `Tag '${tagName}' removed from ${result.modifiedCount} expenses.`
        });

    } catch (error) {
        console.error("Error deleting tag:", error);
        res.status(500).json({ status: 'error', message: 'Failed to delete tag.' });
    }
});

if (require.main === module) {
    const serviceAccount_base64 = process.env.FIREBASE_SERVICE_ACCOUNT_BASE64;
    if (!serviceAccount_base64) {
        throw new Error("FIREBASE_SERVICE_ACCOUNT_BASE64 environment variable not set.");
    }
    const serviceAccount = JSON.parse(Buffer.from(serviceAccount_base64, 'base64').toString('ascii'));

    admin.initializeApp({
        credential: admin.credential.cert(serviceAccount)
    });

    mongoose.connect(process.env.MONGO_URI)
        .then(() => console.log("✅ MongoDB connected successfully."))
        .catch(err => console.error("❌ MongoDB connection error:", err));

    cron.schedule('30 6 * * *', () => {
        console.log("Running recurring invoice update job...");
        updateRecurringInvoices().catch(console.error);
    });

    const PORT = process.env.PORT || 3001;
    app.listen(PORT, () => {
        console.log(`Backend server running on port ${PORT}`);
    });
}

module.exports = app;
