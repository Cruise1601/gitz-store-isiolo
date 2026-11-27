const SUPABASE_URL = "https://lffzrfgztdasxnkljjov.supabase.co";
const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_TlMFIr5fhZrswAar2lEzrw_noKcnnUo";
const supabaseClient = window.supabase.createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY);

const remoteProduct = (product) => ({
  id: product.id,
  name: product.name,
  category: product.category,
  price: Number(product.price),
  stock: product.stock,
  icon: product.icon || "✦",
  image: product.image_url || "",
  description: product.description || ""
});

async function loadRemoteProducts() {
  const { data, error } = await supabaseClient.from("products").select("*").order("created_at", { ascending: false });
  if (error) throw error;
  return data.map(remoteProduct);
}

async function uploadProductImage(imageFile) {
  let imageBitmap;
  if ("createImageBitmap" in window) {
    imageBitmap = await createImageBitmap(imageFile);
  } else {
    const sourceUrl = URL.createObjectURL(imageFile);
    try {
      imageBitmap = await new Promise((resolve, reject) => {
        const image = new Image();
        image.onload = () => resolve(image);
        image.onerror = () => reject(new Error("Unable to read the product photo."));
        image.src = sourceUrl;
      });
    } finally {
      URL.revokeObjectURL(sourceUrl);
    }
  }
  const aspectRatio = 4 / 3;
  const imageWidth = imageBitmap.width || imageBitmap.naturalWidth;
  const imageHeight = imageBitmap.height || imageBitmap.naturalHeight;
  const cropWidth = imageWidth > imageHeight * aspectRatio ? imageHeight * aspectRatio : imageWidth;
  const cropHeight = cropWidth / aspectRatio;
  const canvas = document.createElement("canvas");
  canvas.width = 1200;
  canvas.height = 900;
  const context = canvas.getContext("2d");
  if (!context) throw new Error("Unable to prepare the product photo.");
  context.drawImage(
    imageBitmap,
    (imageWidth - cropWidth) / 2,
    (imageHeight - cropHeight) / 2,
    cropWidth,
    cropHeight,
    0,
    0,
    canvas.width,
    canvas.height
  );
  if (typeof imageBitmap.close === "function") imageBitmap.close();
  const imageBlob = await new Promise((resolve, reject) => {
    canvas.toBlob((blob) => blob ? resolve(blob) : reject(new Error("Unable to process the product photo.")), "image/jpeg", 0.86);
  });
  const path = `${crypto.randomUUID()}.jpg`;
  const upload = await supabaseClient.storage.from("product-images").upload(path, imageBlob, { contentType: "image/jpeg", upsert: false });
  if (upload.error) throw upload.error;
  return supabaseClient.storage.from("product-images").getPublicUrl(path).data.publicUrl;
}

async function createRemoteProduct(product, imageFile) {
  let imageUrl = "";
  if (imageFile) imageUrl = await uploadProductImage(imageFile);
  const { data, error } = await supabaseClient.from("products").insert({
    name: product.name, category: product.category, price: product.price,
    stock: product.stock, icon: product.icon, description: product.description, image_url: imageUrl
  }).select().single();
  if (error) throw error;
  return remoteProduct(data);
}

async function updateRemoteProduct(id, values, imageFile) {
  const updatedValues = { ...values };
  if (imageFile) updatedValues.image_url = await uploadProductImage(imageFile);
  const { data, error } = await supabaseClient.from("products").update(updatedValues).eq("id", id).select().single();
  if (error) throw error;
  return remoteProduct(data);
}

async function deleteRemoteProduct(id) {
  const { error } = await supabaseClient.from("products").delete().eq("id", id);
  if (error) throw error;
}

async function createRemoteOrder(order, items) {
  const { data, error } = await supabaseClient.rpc("create_order_with_items", {
    p_customer_name: order.customer,
    p_email: order.email,
    p_phone: order.phone,
    p_address: order.address,
    p_city: order.city || "",
    p_postal: order.postal || "",
    p_total: order.total,
    p_items: items.map((item) => ({
      product_id: item.id,
      product_name: item.name,
      price: item.price,
      quantity: item.quantity
    }))
  });
  if (error) throw error;
  const createdOrder = data?.[0];
  if (!createdOrder) throw new Error("The order could not be created.");
  return {
    id: createdOrder.order_id,
    order_reference: createdOrder.order_reference,
    receipt_number: createdOrder.receipt_number,
    created_at: createdOrder.created_at,
    payment_status: createdOrder.payment_status
  };
}

async function loadRemoteOrders() {
  const { data, error } = await supabaseClient.from("orders").select("*").order("created_at", { ascending: false });
  if (error) throw error;
  if (!data.length) return [];
  const { data: itemData, error: itemError } = await supabaseClient
    .from("order_items")
    .select("*")
    .in("order_id", data.map((order) => order.id));
  if (itemError) throw itemError;
  return data.map((order) => ({
    id: order.id,
    orderReference: order.order_reference,
    receiptNumber: order.receipt_number,
    total: Number(order.total),
    customer: order.customer_name,
    phone: order.phone,
    email: order.email,
    address: order.address,
    city: order.city,
    postal: order.postal,
    date: order.created_at,
    status: order.payment_status || "pending",
    confirmedAt: order.confirmed_at || null,
    items: itemData.filter((item) => item.order_id === order.id).map((item) => ({
      name: item.product_name,
      price: Number(item.price),
      quantity: item.quantity
    }))
  }));
}

async function updateRemoteOrderStatus(id, status, confirmedAt) {
  const { data, error } = await supabaseClient
    .from("orders")
    .update({ payment_status: status, confirmed_at: confirmedAt })
    .eq("id", id)
    .select()
    .single();
  if (error) throw error;
  return data;
}
